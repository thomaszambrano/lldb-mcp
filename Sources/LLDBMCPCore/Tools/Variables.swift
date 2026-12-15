import Foundation

public struct FrameVariablesArguments: Codable, Sendable {
    public let binary: String
    public let core: String?
    public let frame: Int?
}

public struct Variable: Codable, Sendable, Equatable {
    public let name: String
    public let type: String?
    /// El valor tal y como lo imprime LLDB, con sus saltos de linea si es un
    /// agregado. No se reinterpreta: un `NULL` o un `0x0000000000000000` dicen
    /// cosas distintas sobre lo que el depurador sabe del tipo.
    public let value: String
}

public struct FrameVariablesResult: Codable, Sendable {
    public let frame: Int
    public let symbol: String?
    public let file: String?
    public let line: Int?
    public let variables: [Variable]
    public let shown: Int
    public let total: Int?
    public let truncated: Bool

    init(frame: Int, symbol: String?, file: String?, line: Int?, variables: [Variable]) {
        self.frame = frame
        self.symbol = symbol
        self.file = file
        self.line = line
        self.variables = variables
        shown = variables.count
        total = variables.count
        truncated = false
    }

    private init(_ otro: FrameVariablesResult, keeping count: Int) {
        frame = otro.frame
        symbol = otro.symbol
        file = otro.file
        line = otro.line
        variables = Array(otro.variables.prefix(count))
        shown = min(count, otro.variables.count)
        total = nil
        truncated = true
    }

    func keeping(_ count: Int) -> FrameVariablesResult { FrameVariablesResult(self, keeping: count) }
}

extension FrameVariablesResult: Bounded {
    var itemCount: Int { variables.count }
}

enum Variables {
    static let maxFrame = 1024

    static func commands(frame: Int) -> [String] {
        ["frame select \(frame)", "frame variable --show-types"]
    }

    static func result(from transcript: LLDBTranscript, frame: Int) -> FrameVariablesResult {
        let commands = commands(frame: frame)
        // `frame select` responde con la linea del frame elegido: de ahi sale el
        // contexto, para que las variables no lleguen sin decir de donde son.
        let selected = Frames.parse(transcript.output(of: commands[0]) ?? "").first
        let variables = parse(transcript.output(of: commands[1]) ?? "")
        return FrameVariablesResult(
            frame: selected?.index ?? frame,
            symbol: selected?.symbol,
            file: selected?.file,
            line: selected?.line,
            variables: variables)
    }

    /// `(const Medicion *) m = NULL`, una por linea, y los miembros de un
    /// agregado indentados debajo. La indentacion es lo que distingue una
    /// variable nueva de la continuacion de la anterior.
    static func parse(_ output: String) -> [Variable] {
        var variables: [Variable] = []
        var pending: (name: String, type: String?, value: [String])?

        func flush() {
            guard let pending else { return }
            variables.append(
                Variable(
                    name: pending.name, type: pending.type,
                    // El volcado de un agregado puede ser enorme: se recorta
                    // aqui, no al final, para que no se coma el presupuesto
                    // entero y deje fuera a las demas variables.
                    value: pending.value.joined(separator: "\n").trimmed.clamped()))
        }

        for line in output.split(separator: "\n", omittingEmptySubsequences: false) {
            let indented = line.first?.isWhitespace ?? false
            if indented || line.trimmed.isEmpty {
                pending?.value.append(String(line))
                continue
            }
            guard let declaration = declaration(in: line) else {
                pending?.value.append(String(line))
                continue
            }
            flush()
            pending = declaration
        }
        flush()
        return variables
    }

    private static func declaration(in line: Substring) -> (String, String?, [String])? {
        var rest = line
        var type: String?
        if rest.hasPrefix("("), let cierre = rest.firstIndex(of: ")") {
            type = rest[rest.index(after: rest.startIndex)..<cierre].trimmed
            rest = rest[rest.index(after: cierre)...].drop(while: \.isWhitespace)
        }
        guard let igual = rest.range(of: " = ") else { return nil }
        let name = rest[..<igual.lowerBound].trimmed
        guard !name.isEmpty, !name.contains(" ") else { return nil }
        return (name, type, [String(rest[igual.upperBound...])])
    }
}
