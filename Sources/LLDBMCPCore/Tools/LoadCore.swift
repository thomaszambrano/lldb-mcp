import Foundation

public struct LoadCoreArguments: Codable, Sendable {
    public let binary: String
    public let core: String
}

/// Lo que `load_core` confirma de un coredump.
public struct CoreInfo: Codable, Sendable {
    public let binary: String
    public let core: String
    public let loaded: Bool
    public let arch: String?
    /// La razon de parada tal cual la escribe LLDB, sin normalizar. Leido desde
    /// un core el mismo fallo no se llama igual que leido en vivo.
    public let stopReason: String?
    public let threads: Int
    public let crashedThread: Int?
    /// Donde estaba parado el hilo que fallo: la victima, no necesariamente la causa.
    public let symbol: String?
    public let file: String?
    public let line: Int?
    public let warnings: [String]

    enum CodingKeys: String, CodingKey {
        case binary, core, loaded, arch, threads, symbol, file, line, warnings
        case stopReason = "stop_reason"
        case crashedThread = "crashed_thread"
    }
}

enum LoadCore {
    static let commands = ["thread list"]

    static func info(from transcript: LLDBTranscript, target: LLDBTarget) -> CoreInfo {
        let output = transcript.output(of: "thread list") ?? ""
        let threads = Threads.parse(output)
        let crashed = threads.first { $0.stopReason != nil } ?? threads.first { $0.selected }
        return CoreInfo(
            binary: target.binary,
            core: target.core ?? "",
            // LLDB lo dice en el preambulo; si no lo dijo, no se afirma.
            loaded: transcript.preamble.contains("was loaded"),
            arch: arch(in: transcript.preamble),
            stopReason: crashed?.stopReason,
            threads: threads.count,
            crashedThread: crashed?.index,
            symbol: crashed?.symbol,
            file: crashed?.file,
            line: crashed?.line,
            warnings: transcript.warnings)
    }

    /// `Core file '/ruta/segfault.core' (arm64) was loaded.`
    static func arch(in preamble: String) -> String? {
        guard let linea = preamble.split(whereSeparator: \.isNewline)
            .first(where: { $0.contains("was loaded") }),
            let cerrado = linea.range(of: ") was loaded"),
            let abierto = linea[..<cerrado.lowerBound].lastIndex(of: "(")
        else { return nil }
        return linea[linea.index(after: abierto)..<cerrado.lowerBound].trimmed.nilIfEmpty
    }
}
