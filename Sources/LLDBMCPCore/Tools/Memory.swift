import Foundation

public struct ReadMemoryArguments: Codable, Sendable {
    public let binary: String
    public let core: String?
    public let address: String
    public let length: Int?
}

public struct MemoryResult: Codable, Sendable {
    /// La direccion que pidio el modelo, ya reescrita por este servidor.
    public let address: String
    public let requested: Int
    public let bytes: Int
    /// Hexadecimal continuo, sin separadores: `0100000000000000...`
    public let hex: String
    /// Los mismos bytes como texto, con `.` donde no son imprimibles.
    public let ascii: String
    public let truncated: Bool
}

extension MemoryResult: Bounded {
    var itemCount: Int { bytes }

    /// Recorta las dos representaciones a la vez: dos caracteres de hex por byte.
    func keeping(_ count: Int) -> MemoryResult {
        MemoryResult(
            address: address, requested: requested, bytes: min(count, bytes),
            hex: String(hex.prefix(count * 2)), ascii: String(ascii.prefix(count)),
            truncated: true)
    }
}

enum Memory {
    static let defaultLength = 128
    static let maxLength = 2048

    static func commands(address: String, length: Int) -> [String] {
        ["memory read --size 1 --format x --count \(length) \(address)"]
    }

    static func result(from transcript: LLDBTranscript, address: String, length: Int) throws
        -> MemoryResult
    {
        let command = commands(address: address, length: length)[0]
        let output = transcript.output(of: command) ?? ""
        let bytes = parse(output)
        // Sin bytes no hay nada que devolver, y LLDB ya habra dicho por que:
        // devolver un resultado vacio esconderia el motivo.
        guard !bytes.isEmpty else {
            throw LLDBError.commandFailed(
                exitCode: 0, stderr: output.nilIfEmpty ?? "LLDB no devolvio memoria en \(address)")
        }
        return MemoryResult(
            address: address,
            requested: length,
            bytes: bytes.count,
            hex: bytes.map { String(format: "%02x", $0) }.joined(),
            ascii: String(bytes.map { (32...126).contains($0) ? Character(UnicodeScalar($0)) : "." }),
            truncated: bytes.count < length)
    }

    /// `0x16fdfdb50: 0x01 0x00 0x00 0x00 ...`
    static func parse(_ output: String) -> [UInt8] {
        output.split(whereSeparator: \.isNewline).flatMap { line -> [UInt8] in
            guard let colon = line.firstIndex(of: ":"), line.hasPrefix("0x") else { return [] }
            return line[line.index(after: colon)...]
                .split(whereSeparator: \.isWhitespace)
                .compactMap { campo in
                    guard campo.hasPrefix("0x") else { return nil }
                    return UInt8(campo.dropFirst(2), radix: 16)
                }
        }
    }
}
