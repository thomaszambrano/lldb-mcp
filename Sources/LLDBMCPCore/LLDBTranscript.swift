import Foundation

/// La salida de LLDB partida por comando.
///
/// LLDB hace eco de cada comando como `(lldb) <comando>` antes de su salida, y
/// antepone un preambulo propio: la carga del core y sus avisos. Partir por el
/// eco es lo que permite devolver la salida de un comando sin la del resto, que
/// es de lo que depende todo lo que la fase 3 va a acotar.
///
/// Dos sorpresas, las dos vistas tarde porque las muestras se tomaron con `2>&1`
/// y recortando la primera linea:
///
/// - LLDB hace eco tambien de un comando que nadie pidio: `target create "..."
///   --core "..."`, que es como se abre a si mismo el target. La carga del core
///   es la salida de *ese* eco, no un preambulo suelto. Por eso el preambulo se
///   extiende hasta el primer comando que si se pidio.
/// - Parte de los avisos salen por `stderr`, que va por delante del preambulo.
public struct LLDBTranscript: Sendable {
    /// Lo que LLDB dijo antes del primer comando: avisos y carga del core.
    public let preamble: String
    public let sections: [(command: String, output: String)]

    public func output(of command: String) -> String? {
        sections.first { $0.command == command }?.output
    }

    /// Cuantos avisos se devuelven y cuanto puede medir cada uno. Un target con
    /// cientos de modulos sin simbolos da un aviso por modulo, y la lista de
    /// avisos no es a lo que el modelo vino.
    static let maxWarnings = 20
    static let maxWarningLength = 256

    /// Los avisos del preambulo, uno por linea. Si hay mas de los que caben, la
    /// ultima linea dice cuantos quedaron fuera: se recorta diciendolo.
    public var warnings: [String] {
        let todos = preamble.split(whereSeparator: \.isNewline)
            .filter { $0.hasPrefix("warning:") || $0.hasPrefix("error:") }
            .map { String($0).clamped(to: Self.maxWarningLength) }
        guard todos.count > Self.maxWarnings else { return todos }
        return Array(todos.prefix(Self.maxWarnings))
            + ["... (\(todos.count - Self.maxWarnings) avisos mas, no mostrados)"]
    }

    /// - Parameter requested: los comandos que se pidieron. Todo eco anterior al
    ///   primero de ellos es de LLDB, no nuestro, y va al preambulo.
    public init(stdout: String, stderr: String = "", requested: [String]? = nil) {
        var preamble: [Substring] = []
        var sections: [(String, [Substring])] = []

        for line in stdout.split(separator: "\n", omittingEmptySubsequences: false) {
            if let command = line.echoedCommand, requested?.contains(command) ?? true {
                sections.append((command, []))
            } else if sections.isEmpty {
                preamble.append(line)
            } else {
                sections[sections.count - 1].1.append(line)
            }
        }

        self.preamble = ([stderr.trimmed] + preamble.map(String.init))
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
            .trimmed
        self.sections = sections.map { ($0.0, $0.1.joined(separator: "\n").trimmed) }
    }
}

extension Substring {
    fileprivate var echoedCommand: String? {
        hasPrefix("(lldb) ") ? String(dropFirst("(lldb) ".count)) : nil
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
