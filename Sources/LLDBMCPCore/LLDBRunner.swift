import Foundation
import Synchronization

/// Salida cruda de una invocacion de LLDB.
public struct LLDBOutput: Sendable {
    public let exitCode: Int32
    public let stdout: String
    public let stderr: String
}

/// Los modos en que LLDB puede fallar. Cada caso se convierte en un error MCP
/// legible: un fallo del depurador nunca debe llegar al modelo como cadena vacia.
public enum LLDBError: Error, LocalizedError, Sendable {
    case executableNotFound(path: String)
    case launchFailed(path: String, reason: String)
    case timedOut(seconds: Double, arguments: [String])
    case terminatedBySignal(signal: Int32, stderr: String)
    case commandFailed(exitCode: Int32, stderr: String)
    case targetNotFound(kind: String, path: String)
    case targetNotAFile(kind: String, path: String)
    case targetNotReadable(kind: String, path: String)
    /// Un valor que iba a acabar dentro de un comando de LLDB y no pasa el
    /// filtro. Los comandos se arman por concatenacion, asi que un argumento sin
    /// validar seria inyeccion en el interprete del depurador: justo la
    /// superficie que este servidor existe para no dar.
    case unsafeArgument(name: String, value: String, expected: String)
    case outOfRange(name: String, value: Int, low: Int, high: Int)

    public var errorDescription: String? {
        switch self {
        case .executableNotFound(let path):
            "No hay un ejecutable de LLDB en \(path). Instala las Command Line Tools, o apunta LLDB_MCP_LLDB_PATH a uno."
        case .launchFailed(let path, let reason):
            "No se pudo lanzar \(path): \(reason)"
        case .timedOut(let seconds, let arguments):
            "LLDB no respondio en \(Int(seconds)) s a: lldb \(arguments.joined(separator: " "))"
        case .terminatedBySignal(let signal, let stderr):
            "LLDB murio con la senal \(signal)" + (stderr.isEmpty ? "" : ": \(stderr)")
        case .commandFailed(let exitCode, let stderr):
            "LLDB salio con codigo \(exitCode)" + (stderr.isEmpty ? "" : ": \(stderr)")
        case .targetNotFound(let kind, let path):
            "No existe \(kind): \(path)"
        case .targetNotAFile(let kind, let path):
            "\(kind.capitalized) no es un archivo: \(path)"
        case .targetNotReadable(let kind, let path):
            "No hay permiso de lectura sobre \(kind): \(path)"
        case .unsafeArgument(let name, let value, let expected):
            "El valor de `\(name)` no es aceptable: \(value). Se espera \(expected)."
        case .outOfRange(let name, let value, let low, let high):
            "`\(name)` = \(value) esta fuera de rango: tiene que estar entre \(low) y \(high)."
        }
    }
}

/// Lanza `lldb` como subproceso y recupera su salida.
///
/// Fase 0 solo necesita `--version`. La fase 1 lo extiende a comandos del
/// depurador; la decision sesion persistente contra `--batch` esta en el README.
public struct LLDBRunner: Sendable {
    public static let defaultPath = "/usr/bin/lldb"

    public let path: String
    public let timeout: Duration

    public init(path: String? = nil, timeout: Duration = .seconds(20)) {
        self.path =
            path ?? ProcessInfo.processInfo.environment["LLDB_MCP_LLDB_PATH"] ?? Self.defaultPath
        self.timeout = timeout
    }

    /// Ejecuta LLDB y exige exito. Lanza `LLDBError` si no arranca, se pasa del
    /// tiempo, muere por senal o sale con codigo distinto de cero.
    public func run(_ arguments: [String]) async throws -> LLDBOutput {
        let output = try await capture(arguments)
        guard output.exitCode == 0 else {
            throw LLDBError.commandFailed(
                exitCode: output.exitCode,
                stderr: output.stderr.isEmpty ? output.stdout : output.stderr)
        }
        return output
    }

    /// Como `run`, pero devuelve la salida aunque el codigo de salida no sea cero.
    public func capture(_ arguments: [String]) async throws -> LLDBOutput {
        let path = path
        let seconds = timeout.inSeconds
        return try await Task.detached(priority: .userInitiated) {
            try LLDBRunner.spawn(path: path, arguments: arguments, seconds: seconds)
        }.value
    }

    /// La primera linea de `lldb --version` es la version; lo que sigue es Swift.
    public static func parseVersion(_ output: String) -> String {
        output.split(whereSeparator: \.isNewline)
            .first { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            .map { $0.trimmingCharacters(in: .whitespaces) } ?? "desconocida"
    }

    private static func spawn(path: String, arguments: [String], seconds: Double) throws
        -> LLDBOutput
    {
        guard FileManager.default.isExecutableFile(atPath: path) else {
            throw LLDBError.executableNotFound(path: path)
        }

        let process = Process()
        process.executableURL = URL(filePath: path)
        process.arguments = arguments
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        process.standardInput = FileHandle.nullDevice

        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }

        do {
            try process.run()
        } catch {
            throw LLDBError.launchFailed(path: path, reason: error.localizedDescription)
        }

        // Se drena mientras el proceso vive: esperar primero y leer despues
        // bloquea a LLDB en cuanto su salida pasa del buffer de la tuberia.
        let out = PipeCollector(outPipe)
        let err = PipeCollector(errPipe)

        if exited.wait(timeout: .now() + seconds) == .timedOut {
            process.terminate()
            if exited.wait(timeout: .now() + 2) == .timedOut {
                kill(process.processIdentifier, SIGKILL)
                exited.wait()
            }
            _ = out.text()
            _ = err.text()
            throw LLDBError.timedOut(seconds: seconds, arguments: arguments)
        }

        let stdout = out.text()
        let stderr = err.text()

        if process.terminationReason == .uncaughtSignal {
            throw LLDBError.terminatedBySignal(
                signal: process.terminationStatus, stderr: stderr.isEmpty ? stdout : stderr)
        }
        return LLDBOutput(exitCode: process.terminationStatus, stdout: stdout, stderr: stderr)
    }
}

/// Lee una tuberia hasta EOF en una cola aparte y entrega el texto una vez.
private final class PipeCollector: Sendable {
    private let buffer = Mutex<Data>(Data())
    private let finished = DispatchGroup()

    init(_ pipe: Pipe) {
        let handle = pipe.fileHandleForReading
        finished.enter()
        // Se captura self: Mutex no es copiable y una lista de captura lo consumiria.
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            let data = handle.readDataToEndOfFile()
            buffer.withLock { $0 = data }
            finished.leave()
        }
    }

    func text() -> String {
        finished.wait()
        return buffer.withLock { String(decoding: $0, as: UTF8.self) }
    }
}

extension Duration {
    fileprivate var inSeconds: Double {
        Double(components.seconds) + Double(components.attoseconds) * 1e-18
    }
}
