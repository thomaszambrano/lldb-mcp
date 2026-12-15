import Foundation

/// Lo que `load_target` dice de un binario.
public struct TargetInfo: Codable, Sendable {
    public let binary: String
    public let arch: String?
    public let platform: String?
    public let modules: Int
    public let hasDebugInfo: Bool
    public let warnings: [String]

    enum CodingKeys: String, CodingKey {
        case binary, arch, platform, modules, warnings
        case hasDebugInfo = "has_debug_info"
    }
}

public struct LoadTargetArguments: Codable, Sendable {
    public let binary: String
}

enum LoadTarget {
    static let commands = ["target list", "image list -b"]

    static func info(from transcript: LLDBTranscript, binary: String) -> TargetInfo {
        let attributes = targetAttributes(transcript.output(of: "target list") ?? "")
        let warnings = transcript.warnings
        return TargetInfo(
            binary: binary,
            arch: attributes["arch"],
            platform: attributes["platform"],
            modules: moduleCount(transcript.output(of: "image list -b") ?? ""),
            // LLDB avisa en el preambulo cuando no encuentra simbolos de
            // depuracion. Es su propio juicio, no una deduccion nuestra.
            hasDebugInfo: !warnings.contains { $0.contains("no debug symbols") },
            warnings: warnings)
    }

    /// `* target #0: /ruta ( arch=arm64-apple-macosx26.0.0, platform=host, state=stopped )`
    static func targetAttributes(_ output: String) -> [String: String] {
        guard let line = output.split(whereSeparator: \.isNewline).first(where: {
            $0.contains("target #")
        }),
            let abierto = line.lastIndex(of: "("), let cerrado = line.lastIndex(of: ")"),
            abierto < cerrado
        else { return [:] }

        return line[line.index(after: abierto)..<cerrado]
            .split(separator: ",")
            .reduce(into: [:]) { pares, campo in
                let partes = campo.split(separator: "=", maxSplits: 1)
                guard partes.count == 2 else { return }
                pares[partes[0].trimmed] = partes[1].trimmed
            }
    }

    /// `[  0] segfault`, una linea por modulo cargado.
    static func moduleCount(_ output: String) -> Int {
        output.split(whereSeparator: \.isNewline).count { linea in
            guard linea.hasPrefix("["), let cierre = linea.firstIndex(of: "]") else { return false }
            return Int(linea[linea.index(after: linea.startIndex)..<cierre].trimmed) != nil
        }
    }
}

extension Substring {
    fileprivate var trimmed: String { String(self).trimmingCharacters(in: .whitespaces) }
}
