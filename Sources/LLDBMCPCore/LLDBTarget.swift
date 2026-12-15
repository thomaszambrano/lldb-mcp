import Foundation

/// Lo que se depura: un binario y, cuando lo hay, su coredump.
///
/// Es un valor, no una sesion abierta, y va en cada llamada. Es la consecuencia
/// directa de invocar `lldb --batch` una vez por llamada: no hay estado entre
/// llamadas donde guardar un target, asi que cada herramienta recibe el suyo.
/// La alternativa, una sesion persistente, esta discutida en el README.
public struct LLDBTarget: Sendable, Equatable {
    public let binary: String
    public let core: String?

    /// Comprueba que los archivos existen antes de molestar a LLDB: un error
    /// propio dice que falta el archivo; LLDB diria algo mas largo y mas vago.
    public init(binary: String, core: String? = nil) throws {
        self.binary = try Self.resolve(binary, kind: .binary)
        self.core = try core.map { try Self.resolve($0, kind: .core) }
    }

    enum Kind: String {
        case binary = "el binario"
        case core = "el coredump"
    }

    private static func resolve(_ path: String, kind: Kind) throws -> String {
        let expanded = (path as NSString).expandingTildeInPath
        let url = URL(filePath: expanded).standardizedFileURL
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            throw LLDBError.targetNotFound(kind: kind.rawValue, path: path)
        }
        guard !isDirectory.boolValue else {
            throw LLDBError.targetNotAFile(kind: kind.rawValue, path: url.path)
        }
        guard FileManager.default.isReadableFile(atPath: url.path) else {
            throw LLDBError.targetNotReadable(kind: kind.rawValue, path: url.path)
        }
        return url.path
    }

    /// Los argumentos con los que se invoca LLDB sobre este target.
    func arguments(running commands: [String]) -> [String] {
        var arguments = ["--batch", "--no-lldbinit"]
        if let core { arguments += ["--core", core] }
        arguments += commands.flatMap { ["-o", $0] }
        arguments += ["--", binary]
        return arguments
    }
}

extension LLDBRunner {
    /// Corre comandos contra un target y devuelve la salida partida por comando.
    public func execute(_ commands: [String], on target: LLDBTarget) async throws
        -> LLDBTranscript
    {
        // Sobre un core LLDB sale con codigo distinto de cero aunque todo haya
        // ido bien, asi que aqui no se exige exito: lo que importa es la salida.
        let output = try await capture(target.arguments(running: commands))
        let transcript = LLDBTranscript(
            stdout: output.stdout, stderr: output.stderr, requested: commands)
        guard !transcript.sections.isEmpty else {
            throw LLDBError.commandFailed(
                exitCode: output.exitCode,
                stderr: [output.stderr, output.stdout].first { !$0.trimmed.isEmpty } ?? "sin salida")
        }
        return transcript
    }
}
