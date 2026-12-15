import Foundation
import Testing

@testable import LLDBMCPCore

/// Igual que en las de la fase 1: el texto es salida real de LLDB contra el core
/// del fixture, copiada del paso "Muestras de salida de LLDB" de la CI.
@Suite("Fase 2 — las seis herramientas")
struct ToolsTests {
    static let threadList = """
        Process 0 stopped
        * thread #1: tid = 0x46aa, 0x0000000100000658 segfault`leer_valor(m=0x0000000000000000, indice=0) at segfault.c:37:21, stop reason = ESR_EC_DABORT_EL0 (fault address: 0x8)
        """

    static let backtrace = """
        * thread #1, stop reason = ESR_EC_DABORT_EL0 (fault address: 0x8)
          * frame #0: 0x0000000100000658 segfault`leer_valor(m=0x0000000000000000, indice=0) at segfault.c:37:21
            frame #1: 0x00000001000005d8 segfault`promediar(mediciones=0x0000000000000000, cantidad=3) at segfault.c:43:18
            frame #2: 0x0000000100000548 segfault`main at segfault.c:54:31
            frame #3: 0x00000001805694e4 dyld`start + 6992
        """

    @Test("el backtrace separa victima de culpable, con archivo y linea")
    func parsesBacktrace() throws {
        let frames = Frames.parse(Self.backtrace)
        #expect(frames.count == 4)

        let cero = frames[0]
        #expect(cero.index == 0)
        #expect(cero.selected)  // donde esta parado, no donde esta la causa
        #expect(cero.module == "segfault")
        #expect(cero.symbol == "leer_valor(m=0x0000000000000000, indice=0)")
        #expect(cero.file == "segfault.c")
        #expect(cero.line == 37)
        #expect(cero.column == 21)

        #expect(frames[2].symbol == "main")
        #expect(frames[2].line == 54)
        #expect(!frames[2].selected)

        // Un frame sin informacion de depuracion: simbolo con desplazamiento y
        // ningun archivo. No se inventa una posicion.
        #expect(frames[3].module == "dyld")
        #expect(frames[3].symbol == "start + 6992")
        #expect(frames[3].file == nil)
        #expect(frames[3].line == nil)
    }

    @Test("el limite recorta y dice que recorto, sin fingir un total")
    func reportsTruncation() {
        let transcript = LLDBTranscript(
            stdout: "(lldb) \(Backtrace.commands(limit: 2)[0])\n\(Self.backtrace)")
        let recortado = Backtrace.result(from: transcript, limit: 2)
        #expect(recortado.shown == 2)
        #expect(recortado.truncated)
        #expect(recortado.total == nil)
        #expect(recortado.stopReason == "ESR_EC_DABORT_EL0 (fault address: 0x8)")
        #expect(recortado.thread == 1)

        let completo = LLDBTranscript(
            stdout: "(lldb) \(Backtrace.commands(limit: 20)[0])\n\(Self.backtrace)")
        let entero = Backtrace.result(from: completo, limit: 20)
        #expect(entero.shown == 4)
        #expect(entero.truncated == false)
        #expect(entero.total == 4)
    }

    @Test("un hilo trae tid, posicion y razon de parada, cada cosa en su campo")
    func parsesThreadList() throws {
        let hilos = Threads.parse(Self.threadList)
        let hilo = try #require(hilos.first)
        #expect(hilos.count == 1)
        #expect(hilo.index == 1)
        #expect(hilo.selected)
        #expect(hilo.tid == "0x46aa")
        #expect(hilo.stopReason == "ESR_EC_DABORT_EL0 (fault address: 0x8)")
        #expect(hilo.symbol == "leer_valor(m=0x0000000000000000, indice=0)")
        #expect(hilo.file == "segfault.c")
        #expect(hilo.line == 37)
    }

    @Test("load_core confirma la carga y senala el hilo que fallo")
    func describesCore() throws {
        let transcript = LLDBTranscript(
            stdout: """
                Core file '/tmp/segfault.core' (arm64) was loaded.
                (lldb) thread list
                \(Self.threadList)
                """)
        let target = try LLDBTarget(binary: "/bin/ls", core: nil)
        let info = LoadCore.info(from: transcript, target: target)
        #expect(info.loaded)
        #expect(info.arch == "arm64")
        #expect(info.threads == 1)
        #expect(info.crashedThread == 1)
        #expect(info.line == 37)
        // Literal, no normalizado: desde el core LLDB no dice EXC_BAD_ACCESS.
        #expect(info.stopReason == "ESR_EC_DABORT_EL0 (fault address: 0x8)")
    }

    /// Lo que delato el fallo: `load_core` decia `loaded: false` con el core
    /// cargado. LLDB hace eco de un comando que nadie pidio —el `target create`
    /// con el que se abre a si mismo— y la carga del core es la salida de ese
    /// eco. El texto es el de la CI, con las corrientes ya sin mezclar.
    @Test("el eco que LLDB se inventa cuenta como preambulo, no como comando")
    func foldsSyntheticEchoIntoPreamble() throws {
        let transcript = LLDBTranscript(
            stdout: """
                (lldb) target create "fixtures/segfault" --core "fixtures/segfault.core"
                Core file '/Users/runner/work/lldb-mcp/lldb-mcp/fixtures/segfault.core' (arm64) was loaded.
                (lldb) thread list
                \(Self.threadList)
                """,
            requested: ["thread list"])
        #expect(transcript.sections.map(\.command) == ["thread list"])
        #expect(transcript.preamble.contains("was loaded"))

        let info = LoadCore.info(from: transcript, target: try LLDBTarget(binary: "/bin/ls"))
        #expect(info.loaded)
        #expect(info.arch == "arm64")
        #expect(info.crashedThread == 1)
    }

    @Test("los avisos por stderr tambien entran en el preambulo")
    func readsPreambleFromStderr() {
        let transcript = LLDBTranscript(
            stdout: "(lldb) thread list\nProcess 0 stopped",
            stderr: "warning: (arm64) /bin/raro no debug symbols in executable")
        #expect(transcript.warnings.count == 1)
        #expect(transcript.output(of: "thread list") == "Process 0 stopped")
    }

    @Test("sin el aviso de carga, load_core no afirma que cargo")
    func doesNotClaimLoad() throws {
        let transcript = LLDBTranscript(stdout: "(lldb) thread list\nProcess 0 stopped")
        let info = LoadCore.info(
            from: transcript, target: try LLDBTarget(binary: "/bin/ls"))
        #expect(info.loaded == false)
        #expect(info.arch == nil)
    }

    @Test("las variables se leen con su tipo, y un agregado no se parte en varias")
    func parsesVariables() throws {
        let variables = Variables.parse(
            """
            (const Medicion *) m = NULL
            (int) indice = 0
            (Medicion) copia = {
              valor = 0
              escala = 1
            }
            (int) escala = 1
            """)
        #expect(variables.map(\.name) == ["m", "indice", "copia", "escala"])
        #expect(variables[0].type == "const Medicion *")
        #expect(variables[0].value == "NULL")
        #expect(variables[2].value.contains("escala = 1"))
        #expect(variables[3].value == "1")
    }

    @Test("la memoria vuelve como bytes, en hex y como texto")
    func parsesMemory() {
        let bytes = Memory.parse(
            """
            0x16fdfdb50: 0x48 0x6f 0x6c 0x61 0x00 0x00 0x00 0x00
            0x16fdfdb58: 0x01 0x00 0x00 0x00 0x00 0x00 0x00 0x00
            """)
        #expect(bytes.count == 16)
        #expect(Array(bytes.prefix(4)) == [0x48, 0x6f, 0x6c, 0x61])
    }

    @Test("el desensamblado marca la instruccion donde esta parado")
    func parsesDisassembly() throws {
        let salida = """
            segfault`leer_valor:
                0x100000654 <+28>: ldr    x8, [sp, #0x8]
            ->  0x100000658 <+32>: ldr    d0, [x8, #0x8]
                0x100000678 <+64>: ret
            """
        #expect(Disassembly.function(in: salida) == "segfault`leer_valor:")
        let instrucciones = Disassembly.parse(salida)
        #expect(instrucciones.count == 3)
        #expect(instrucciones[1].current)
        #expect(instrucciones[1].address == "0x100000658")
        #expect(instrucciones[1].offset == 32)
        #expect(instrucciones[1].mnemonic == "ldr")
        #expect(instrucciones[1].operands == "d0, [x8, #0x8]")
        // `ret` no lleva operandos: el campo queda nulo, no vacio.
        #expect(instrucciones[2].operands == nil)
        #expect(!instrucciones[0].current)
    }

    @Test("un simbolo que no es un simbolo se rechaza antes de llegar a LLDB")
    func rejectsCommandInjection() throws {
        #expect(try Arguments.symbol("leer_valor") == "leer_valor")
        #expect(try Arguments.symbol("_ZN3foo3barEv") == "_ZN3foo3barEv")
        for intento in [
            "leer_valor --source", "foo\nexpression 1+1", "foo; quit", "", "foo bar",
            "$(whoami)", "`id`",
        ] {
            #expect(throws: LLDBError.self) { try Arguments.symbol(intento) }
        }
    }

    @Test("las direcciones se reescriben, no se pasan tal cual")
    func rewritesAddresses() throws {
        #expect(try Arguments.address("0x100000658") == "0x100000658")
        #expect(try Arguments.address("0X100000658") == "0x100000658")
        #expect(try Arguments.address("4294968920") == "0x100000658")
        #expect(try Arguments.address("$sp") == "$sp")
        for intento in ["0x100000658 --force", "$sp; quit", "0xzz", "$", "memory"] {
            #expect(throws: LLDBError.self) { try Arguments.address(intento) }
        }
    }

    @Test("los limites se comprueban, y fuera de rango se dice cual y por que")
    func boundsArguments() throws {
        #expect(try Arguments.bounded(nil, default: 20, 1...200, name: "limit") == 20)
        #expect(try Arguments.bounded(5, default: 20, 1...200, name: "limit") == 5)
        #expect(throws: LLDBError.self) {
            try Arguments.bounded(0, default: 20, 1...200, name: "limit")
        }
        #expect(throws: LLDBError.self) {
            try Arguments.bounded(10_000, default: 20, 1...200, name: "limit")
        }
    }

    @Test("desensamblar exige o simbolo o direccion")
    func requiresSymbolOrAddress() throws {
        #expect(
            try Disassembly.commands(symbol: "leer_valor", address: nil, count: 40)
                == ["disassemble --name leer_valor"])
        #expect(
            try Disassembly.commands(symbol: nil, address: "0x1000", count: 10)
                == ["disassemble --start-address 0x1000 --count 10"])
        #expect(throws: LLDBError.self) {
            try Disassembly.commands(symbol: nil, address: nil, count: 40)
        }
    }
}
