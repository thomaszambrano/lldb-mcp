import Foundation

public struct BacktraceArguments: Codable, Sendable {
    public let binary: String
    public let core: String?
    public let limit: Int?
}

public struct BacktraceResult: Codable, Sendable {
    public let thread: Int?
    public let stopReason: String?
    public let frames: [Frame]
    public let shown: Int
    /// Nulo cuando la pila venia cortada: entonces no se sabe cuantos frames hay.
    public let total: Int?
    public let truncated: Bool

    enum CodingKeys: String, CodingKey {
        case thread, frames, shown, total, truncated
        case stopReason = "stop_reason"
    }
}

extension BacktraceResult: Bounded {
    var itemCount: Int { frames.count }

    func keeping(_ count: Int) -> BacktraceResult {
        BacktraceResult(
            thread: thread, stopReason: stopReason, frames: Array(frames.prefix(count)),
            shown: min(count, frames.count), total: nil, truncated: true)
    }
}

enum Backtrace {
    static let defaultLimit = 20
    static let maxLimit = 200

    /// Se piden `limit + 1` frames a proposito: si LLDB devuelve el de mas, la
    /// pila sigue y `truncated` lo puede afirmar sin adivinar.
    static func commands(limit: Int) -> [String] { ["bt -c \(limit + 1)"] }

    static func result(from transcript: LLDBTranscript, limit: Int) -> BacktraceResult {
        let output = transcript.output(of: commands(limit: limit)[0]) ?? ""
        let frames = Frames.parse(output)
        let truncated = frames.count > limit
        return BacktraceResult(
            thread: Frames.threadNumber(in: output),
            stopReason: Frames.stopReason(in: output),
            frames: Array(frames.prefix(limit)),
            shown: min(frames.count, limit),
            total: truncated ? nil : frames.count,
            truncated: truncated)
    }
}
