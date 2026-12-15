import Foundation

public struct ThreadsArguments: Codable, Sendable {
    public let binary: String
    public let core: String?
}

/// Un hilo de `thread list`. Campos planos por la misma razon que en `Frame`.
public struct ThreadInfo: Codable, Sendable, Equatable {
    public let index: Int
    public let selected: Bool
    public let tid: String?
    public let stopReason: String?
    public let pc: String?
    public let module: String?
    public let symbol: String?
    public let file: String?
    public let line: Int?

    enum CodingKeys: String, CodingKey {
        case index, selected, tid, pc, module, symbol, file, line
        case stopReason = "stop_reason"
    }
}

public struct ThreadsResult: Codable, Sendable {
    public let threads: [ThreadInfo]
    public let shown: Int
    /// Nulo cuando se recorto: entonces no se sabe cuantos habia.
    public let total: Int?
    public let truncated: Bool

    init(threads: [ThreadInfo]) {
        self.threads = threads
        shown = threads.count
        total = threads.count
        truncated = false
    }

    private init(threads: [ThreadInfo], shown: Int) {
        self.threads = threads
        self.shown = shown
        total = nil
        truncated = true
    }

    func keeping(_ count: Int) -> ThreadsResult {
        ThreadsResult(threads: Array(threads.prefix(count)), shown: min(count, threads.count))
    }
}

extension ThreadsResult: Bounded {
    var itemCount: Int { threads.count }
}

enum Threads {
    static let commands = ["thread list"]

    /// `* thread #1: tid = 0x46aa, 0x... segfault`leer_valor(...) at segfault.c:37:21, stop reason = ...`
    static func parse(_ output: String) -> [ThreadInfo] {
        output.split(whereSeparator: \.isNewline).compactMap { raw in
            var rest = Substring(raw.trimmed)
            let selected = rest.hasPrefix("*")
            if selected { rest = rest.dropFirst().drop(while: \.isWhitespace) }
            guard rest.hasPrefix("thread #") else { return nil }
            rest = rest.dropFirst("thread #".count)
            guard let colon = rest.firstIndex(of: ":"), let index = Int(rest[..<colon])
            else { return nil }

            var cuerpo = rest[rest.index(after: colon)...]
            let stopReason = Frames.stopReason(in: String(cuerpo))
            // La razon de parada va al final, separada por coma: fuera antes de
            // leer la posicion, o se colaria en el nombre del archivo.
            if let marca = cuerpo.range(of: ", stop reason = ") {
                cuerpo = cuerpo[..<marca.lowerBound]
            }

            var tid: String?
            if let marca = cuerpo.range(of: "tid = ") {
                let resto = cuerpo[marca.upperBound...]
                let fin = resto.firstIndex(of: ",") ?? resto.endIndex
                tid = resto[..<fin].trimmed.nilIfEmpty
                cuerpo = fin < resto.endIndex ? resto[resto.index(after: fin)...] : ""
            }

            let location = CodeLocation(parsing: String(cuerpo))
            return ThreadInfo(
                index: index, selected: selected, tid: tid, stopReason: stopReason,
                pc: location.pc, module: location.module, symbol: location.symbol,
                file: location.file, line: location.line)
        }
    }
}
