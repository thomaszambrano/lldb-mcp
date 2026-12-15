import Foundation

public struct DisassembleArguments: Codable, Sendable {
    public let binary: String
    public let core: String?
    public let symbol: String?
    public let address: String?
    public let count: Int?
}

public struct Instruction: Codable, Sendable, Equatable {
    public let address: String
    /// Desplazamiento desde el inicio de la funcion: `<+32>`.
    public let offset: Int?
    public let mnemonic: String
    public let operands: String?
    /// La instruccion que LLDB marca con `->`: donde esta parado el proceso.
    public let current: Bool
}

public struct DisassemblyResult: Codable, Sendable {
    /// La cabecera que imprime LLDB: `segfault`leer_valor:`
    public let function: String?
    public let instructions: [Instruction]
    public let shown: Int
    public let total: Int
    public let truncated: Bool
}

extension DisassemblyResult: Bounded {
    var itemCount: Int { instructions.count }

    func keeping(_ count: Int) -> DisassemblyResult {
        DisassemblyResult(
            function: function, instructions: Array(instructions.prefix(count)),
            shown: min(count, instructions.count), total: total, truncated: true)
    }
}

enum Disassembly {
    static let defaultCount = 40
    static let maxCount = 400

    /// Por simbolo LLDB desensambla la funcion entera y el recorte lo hace este
    /// servidor; por direccion el recorte lo hace LLDB, que es mas barato.
    static func commands(symbol: String?, address: String?, count: Int) throws -> [String] {
        if let symbol {
            return ["disassemble --name \(try Arguments.symbol(symbol))"]
        }
        guard let address else {
            throw LLDBError.unsafeArgument(
                name: "symbol", value: "", expected: "o `symbol` o `address`, uno de los dos")
        }
        return ["disassemble --start-address \(try Arguments.address(address)) --count \(count)"]
    }

    static func result(from transcript: LLDBTranscript, command: String, count: Int)
        -> DisassemblyResult
    {
        let output = transcript.output(of: command) ?? ""
        let instructions = parse(output)
        return DisassemblyResult(
            function: function(in: output),
            instructions: Array(instructions.prefix(count)),
            shown: min(instructions.count, count),
            total: instructions.count,
            truncated: instructions.count > count)
    }

    static func function(in output: String) -> String? {
        output.split(whereSeparator: \.isNewline)
            .first { $0.hasSuffix(":") && $0.contains("`") }
            .map { $0.trimmed }
    }

    /// `->  0x100000658 <+32>: ldr    d0, [x8, #0x8]`
    static func parse(_ output: String) -> [Instruction] {
        output.split(whereSeparator: \.isNewline).compactMap { raw in
            var rest = Substring(raw.trimmed)
            let current = rest.hasPrefix("->")
            if current { rest = rest.dropFirst(2).drop(while: \.isWhitespace) }
            guard rest.hasPrefix("0x"), let colon = rest.firstIndex(of: ":") else { return nil }

            var head = rest[..<colon]
            var offset: Int?
            if let abierto = head.range(of: "<+"), let cerrado = head.range(of: ">") {
                offset = Int(head[abierto.upperBound..<cerrado.lowerBound])
                head = head[..<abierto.lowerBound]
            }
            let body = rest[rest.index(after: colon)...].trimmed
            guard !body.isEmpty else { return nil }
            let partes = body.split(maxSplits: 1, whereSeparator: \.isWhitespace)
            return Instruction(
                address: head.trimmed,
                offset: offset,
                mnemonic: String(partes[0]),
                operands: partes.count > 1 ? partes[1].trimmed.nilIfEmpty : nil,
                current: current)
        }
    }
}
