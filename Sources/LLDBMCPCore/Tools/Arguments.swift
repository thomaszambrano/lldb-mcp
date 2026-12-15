import Foundation

/// Filtros de los valores que acaban dentro de un comando de LLDB.
///
/// Los comandos se arman concatenando texto (`disassemble --name <simbolo>`), asi
/// que todo lo que venga del modelo pasa por aqui antes. Un simbolo con un salto
/// de linea o un `--flag` dentro no es un simbolo: es un comando distinto del que
/// se penso, y la tesis del repo es que la superficie sea exactamente la que se
/// documenta.
enum Arguments {
    static func bounded(_ value: Int?, default fallback: Int, _ range: ClosedRange<Int>, name: String)
        throws -> Int
    {
        let value = value ?? fallback
        guard range.contains(value) else {
            throw LLDBError.outOfRange(
                name: name, value: value, low: range.lowerBound, high: range.upperBound)
        }
        return value
    }

    /// Identificadores de simbolo: C, C++ (`::`), Objective-C (`[Clase metodo]`)
    /// y los mangled de Swift (`$s4main...`).
    private static let symbolCharacters = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_$.:+[]")

    static func symbol(_ value: String) throws -> String {
        let trimmed = value.trimmed
        guard !trimmed.isEmpty, trimmed.count <= 512,
            trimmed.unicodeScalars.allSatisfy(symbolCharacters.contains)
        else {
            throw LLDBError.unsafeArgument(
                name: "symbol", value: value,
                expected: "un nombre de simbolo: letras, digitos, `_$.:+[]`, sin espacios")
        }
        return trimmed
    }

    /// Una direccion: hexadecimal, decimal, o un registro como `$sp`.
    ///
    /// Se devuelve reescrita, no tal cual: lo hexadecimal y lo decimal se parsean
    /// a entero y se vuelven a imprimir, asi que lo que llega a LLDB lo escribio
    /// este codigo. De los registros solo se acepta el nombre.
    static func address(_ value: String) throws -> String {
        let trimmed = value.trimmed.lowercased()
        if trimmed.hasPrefix("$") {
            let name = trimmed.dropFirst()
            guard !name.isEmpty, name.count <= 8,
                name.allSatisfy({ $0.isLowercase && $0.isLetter || $0.isNumber })
            else {
                throw LLDBError.unsafeArgument(
                    name: "address", value: value, expected: "un registro como $sp, $fp o $pc")
            }
            return trimmed
        }
        let digits = trimmed.hasPrefix("0x") ? String(trimmed.dropFirst(2)) : trimmed
        let parsed = trimmed.hasPrefix("0x") ? UInt64(digits, radix: 16) : UInt64(digits)
        guard let parsed else {
            throw LLDBError.unsafeArgument(
                name: "address", value: value,
                expected: "una direccion en hexadecimal (0x100000658), en decimal, o un registro ($sp)")
        }
        return "0x" + String(parsed, radix: 16)
    }
}
