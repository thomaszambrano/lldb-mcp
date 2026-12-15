import Foundation
import Testing

@testable import LLDBMCPCore

@Suite("Fase 3 — la salida va acotada")
struct BudgetTests {
    /// Una funcion larga de verdad: `disassemble` sin acotar es el caso que
    /// motiva todo esto.
    static func disassembly(instructions: Int) -> DisassemblyResult {
        let salida =
            ["segfault`funcion_larga:"]
            + (0..<instructions).map { i in
                "    0x1000006\(String(format: "%02x", i % 256)) <+\(i * 4)>: ldr    x8, [sp, #0x8]"
            }
        return Disassembly.result(
            from: LLDBTranscript(stdout: "(lldb) disassemble --name x\n" + salida.joined(separator: "\n")),
            command: "disassemble --name x",
            count: Disassembly.maxCount)
    }

    @Test("un desensamblado que no cabe se recorta, y lo dice")
    func trimsDisassembly() {
        let entero = Self.disassembly(instructions: 400)
        #expect(entero.instructions.count == 400)
        #expect(Budget.size(entero) > Budget.maxBytes)  // sin acotar no cabria

        let acotado = Budget.fit(entero)
        #expect(Budget.size(acotado) <= Budget.maxBytes)
        #expect(acotado.truncated)
        #expect(acotado.shown == acotado.instructions.count)
        #expect(acotado.shown < 400)
        // El total se sigue sabiendo: lo dijo LLDB antes de recortar.
        #expect(acotado.total == 400)
    }

    @Test("lo que cabe no se toca, ni se marca como recortado")
    func leavesSmallResultsAlone() {
        let corto = Self.disassembly(instructions: 10)
        let acotado = Budget.fit(corto)
        #expect(acotado.truncated == false)
        #expect(acotado.shown == 10)
        #expect(acotado.instructions == corto.instructions)
    }

    @Test("una pila larguisima se recorta sin fingir un total")
    func trimsBacktrace() {
        let frames = (0..<500).map { i in
            "    frame #\(i): 0x000000010000065\(i % 10) segfault`nivel_\(i)(profundidad=\(i)) at segfault.c:\(i):5"
        }
        let transcript = LLDBTranscript(
            stdout: "(lldb) \(Backtrace.commands(limit: 400)[0])\n" + frames.joined(separator: "\n"))
        let acotado = Budget.fit(Backtrace.result(from: transcript, limit: 400))
        #expect(Budget.size(acotado) <= Budget.maxBytes)
        #expect(acotado.truncated)
        #expect(acotado.total == nil)
        #expect(acotado.frames.count == acotado.shown)
    }

    @Test("el volcado de una variable enorme no se come a las demas")
    func clampsHugeVariableValue() {
        let volcado = (0..<2000).map { "  campo_\($0) = \($0)" }.joined(separator: "\n")
        let variables = Variables.parse(
            """
            (Grande) grande = {
            \(volcado)
            }
            (int) importante = 42
            """)
        #expect(variables.count == 2)
        #expect(variables[0].value.count <= Budget.maxString + 64)
        #expect(variables[0].value.contains("recortado"))
        // La segunda variable sigue ahi: el recorte es por campo, no por lista.
        #expect(variables[1].name == "importante")
        #expect(variables[1].value == "42")
    }

    @Test("la memoria se recorta en hex y en texto a la vez")
    func trimsMemoryConsistently() {
        let bytes = (0..<2048).map { UInt8($0 % 256) }
        let resultado = MemoryResult(
            address: "0x1000", requested: 2048, bytes: bytes.count,
            hex: bytes.map { String(format: "%02x", $0) }.joined(),
            ascii: String(repeating: ".", count: bytes.count), truncated: false)
        let acotado = Budget.fit(resultado)
        #expect(Budget.size(acotado) <= Budget.maxBytes)
        #expect(acotado.hex.count == acotado.bytes * 2)
        #expect(acotado.ascii.count == acotado.bytes)
    }

    @Test("cientos de avisos no son la respuesta: se recortan diciendo cuantos")
    func trimsWarnings() {
        let avisos = (0..<100).map { "warning: (arm64) modulo_\($0) no debug symbols" }
        let transcript = LLDBTranscript(
            stdout: "(lldb) target list\nCurrent targets:", stderr: avisos.joined(separator: "\n"))
        let warnings = transcript.warnings
        #expect(warnings.count == LLDBTranscript.maxWarnings + 1)
        #expect(warnings.last?.contains("80 avisos mas") == true)
    }

    @Test("un aviso kilometrico se recorta y lo dice en el propio valor")
    func clampsLongWarning() {
        let largo = "warning: " + String(repeating: "x", count: 5000)
        let warnings = LLDBTranscript(stdout: "(lldb) target list", stderr: largo).warnings
        #expect(warnings.count == 1)
        #expect(warnings[0].count < 400)
        #expect(warnings[0].contains("5009 caracteres"))
    }
}
