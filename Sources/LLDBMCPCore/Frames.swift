import Foundation

/// Un punto del codigo tal y como LLDB lo escribe en una linea de frame o de hilo:
/// `0x0000000100000658 segfault`leer_valor(m=0x0, indice=0) at segfault.c:37:21`.
///
/// Se parsea una sola vez y lo usan `backtrace`, `list_threads`, `load_core` y
/// `frame_variables`: las cuatro reciben de LLDB exactamente el mismo formato.
public struct CodeLocation: Sendable, Equatable {
    public var pc: String?
    public var module: String?
    /// El simbolo con sus argumentos, literal. No se parte en nombre y
    /// argumentos porque los valores pueden traer comas y parentesis dentro.
    public var symbol: String?
    public var file: String?
    public var line: Int?
    public var column: Int?

    public init() {}

    public init(parsing text: String) {
        var rest = Substring(text.trimmed)

        if rest.hasPrefix("0x"), let espacio = rest.firstIndex(of: " ") {
            pc = String(rest[..<espacio])
            rest = rest[rest.index(after: espacio)...]
        }
        if let backtick = rest.firstIndex(of: "`") {
            module = String(rest[..<backtick])
            rest = rest[rest.index(after: backtick)...]
        }
        // `options: .backwards`: el nombre de un simbolo puede contener " at ",
        // el de un archivo no viene despues de otro.
        if let at = rest.range(of: " at ", options: .backwards) {
            symbol = rest[..<at.lowerBound].trimmed.clamped().nilIfEmpty
            let origen = rest[at.upperBound...].split(separator: ":")
            file = origen.first.map(String.init)
            if origen.count > 1 { line = Int(origen[1]) }
            if origen.count > 2 { column = Int(origen[2]) }
        } else {
            symbol = rest.trimmed.clamped().nilIfEmpty
        }
    }
}

/// Un frame de la pila. Los campos de `CodeLocation` van planos, no anidados:
/// un backtrace son veinte de estos y cada nivel de anidamiento se paga en
/// contexto del modelo.
public struct Frame: Codable, Sendable, Equatable {
    public let index: Int
    /// El frame marcado con `*` por LLDB: donde esta parado el hilo.
    public let selected: Bool
    public let pc: String?
    public let module: String?
    public let symbol: String?
    public let file: String?
    public let line: Int?
    public let column: Int?

    init(index: Int, selected: Bool, location: CodeLocation) {
        self.index = index
        self.selected = selected
        pc = location.pc
        module = location.module
        symbol = location.symbol
        file = location.file
        line = location.line
        column = location.column
    }
}

enum Frames {
    /// `  * frame #0: 0x... segfault`leer_valor(...) at segfault.c:37:21`
    static func parse(_ output: String) -> [Frame] {
        output.split(whereSeparator: \.isNewline).compactMap { raw in
            var rest = Substring(raw.trimmed)
            let selected = rest.hasPrefix("*")
            if selected { rest = rest.dropFirst().drop(while: \.isWhitespace) }
            guard rest.hasPrefix("frame #") else { return nil }
            rest = rest.dropFirst("frame #".count)
            guard let colon = rest.firstIndex(of: ":"), let index = Int(rest[..<colon])
            else { return nil }
            return Frame(
                index: index,
                selected: selected,
                location: CodeLocation(parsing: String(rest[rest.index(after: colon)...])))
        }
    }

    /// `stop reason = ESR_EC_DABORT_EL0 (fault address: 0x8)`, hasta fin de linea.
    ///
    /// Se devuelve literal. El mismo fallo se llama `EXC_BAD_ACCESS` leido en
    /// vivo y `ESR_EC_DABORT_EL0` leido desde el core: reescribirlo a un nombre
    /// canonico seria inventar una equivalencia que LLDB no afirma.
    static func stopReason(in text: String) -> String? {
        guard let marca = text.range(of: "stop reason = ") else { return nil }
        return text[marca.upperBound...].prefix { !$0.isNewline }.trimmed.nilIfEmpty
    }

    /// El numero de hilo de una linea `* thread #1, stop reason = ...`.
    static func threadNumber(in text: String) -> Int? {
        guard let marca = text.range(of: "thread #") else { return nil }
        return Int(text[marca.upperBound...].prefix { $0.isNumber })
    }
}

extension Substring {
    var trimmed: String { String(self).trimmingCharacters(in: .whitespaces) }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
