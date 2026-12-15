import Foundation

/// El tope de salida de una herramienta.
///
/// Un `disassemble` sin acotar devuelve decenas de miles de caracteres y
/// envenena el contexto del modelo: lo que entra una vez ya no se puede sacar.
/// Asi que ninguna respuesta pasa de `maxBytes`, y cuando hay que recortar se
/// dice —`truncated`, `shown`, `total`— en vez de entregar una lista corta que
/// parece completa.
///
/// El tope se mide sobre el JSON que este codigo serializa. El SDK ademas
/// repite ese mismo JSON como texto en `content`, porque el protocolo lo pide
/// para clientes que no leen `structuredContent`, asi que una llamada cuesta
/// aproximadamente el doble de este tope. Es duplicacion del protocolo, no de
/// este servidor, pero se cuenta igual.
public enum Budget {
    public static let maxBytes = 8 * 1024
    /// Tope de una cadena suelta. Un valor de variable puede ser un struct
    /// entero volcado, y un solo campo no debe agotar el presupuesto.
    public static let maxString = 1024

    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }()

    static func size(_ value: some Encodable) -> Int {
        ((try? encoder.encode(value)) ?? Data()).count
    }

    /// Recorta hasta que quepa, por busqueda binaria sobre el numero de
    /// elementos. Si ni sin elementos cabe, devuelve eso: el resto de la
    /// respuesta ya esta acotado campo a campo.
    static func fit<T: Bounded>(_ value: T) -> T {
        guard size(value) > maxBytes else { return value }
        var low = 0
        var high = value.itemCount
        while low < high {
            let mid = (low + high + 1) / 2
            if size(value.keeping(mid)) <= maxBytes { low = mid } else { high = mid - 1 }
        }
        return value.keeping(low)
    }
}

/// Una respuesta que se puede recortar porque su peso esta en una lista.
protocol Bounded: Encodable {
    var itemCount: Int { get }
    /// Una copia con como mucho `count` elementos, que ademas afirma que
    /// recorto: un resultado recortado nunca se devuelve como si fuera entero.
    func keeping(_ count: Int) -> Self
}

extension String {
    /// Recorta por caracteres y lo dice en el propio valor, porque el modelo lee
    /// el valor y no el esquema.
    func clamped(to limit: Int = Budget.maxString) -> String {
        guard count > limit else { return self }
        return String(prefix(limit)) + "... (recortado, \(count) caracteres en total)"
    }
}
