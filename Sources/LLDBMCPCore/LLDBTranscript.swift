import Foundation

/// La salida de LLDB partida por comando.
///
/// LLDB hace eco de cada comando como `(lldb) <comando>` antes de su salida, y
/// antepone un preambulo propio: la carga del core y sus avisos. Partir por el
/// eco es lo que permite devolver la salida de un comando sin la del resto, que
/// es de lo que depende todo lo que la fase 3 va a acotar.
///
/// El preambulo se arma con `stderr` por delante: LLDB manda ahi la carga del
/// core y buena parte de los avisos, y eso se vio tarde, porque las muestras se
/// tomaron con `2>&1` y la distincion se habia perdido en el log.
public struct LLDBTranscript: Sendable {
    /// Lo que LLDB dijo antes del primer comando: avisos y carga del core.
    public let preamble: String
    public let sections: [(command: String, output: String)]

    public func output(of command: String) -> String? {
        sections.first { $0.command == command }?.output
    }

    /// Los avisos del preambulo, uno por linea, sin el prefijo de LLDB.
    public var warnings: [String] {
        preamble.split(whereSeparator: \.isNewline)
            .filter { $0.hasPrefix("warning:") || $0.hasPrefix("error:") }
            .map { String($0) }
    }

    public init(stdout: String, stderr: String = "") {
        var preamble: [Substring] = []
        var sections: [(String, [Substring])] = []

        for line in stdout.split(separator: "\n", omittingEmptySubsequences: false) {
            if let command = line.echoedCommand {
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
