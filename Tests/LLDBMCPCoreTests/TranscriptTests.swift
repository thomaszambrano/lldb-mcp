import Foundation
import Testing

@testable import LLDBMCPCore

/// El texto de estas pruebas es salida real de LLDB, copiada del paso
/// "Muestras de salida de LLDB" de la CI contra el core del fixture.
@Suite("Fase 1 — partir y leer la salida de LLDB")
struct TranscriptTests {
    static let salidaReal = """
        Core file '/Users/runner/work/lldb-mcp/lldb-mcp/fixtures/segfault.core' (arm64) was loaded.
        (lldb) target list
        Current targets:
        * target #0: /Users/runner/work/lldb-mcp/lldb-mcp/fixtures/segfault ( arch=arm64-apple-macosx26.0.0, platform=host, state=stopped )
        (lldb) image list -b
        [  0] segfault
        [  1] libSystem.B.dylib
        [  2] dyld
        """

    @Test("el preambulo no se mezcla con la salida del primer comando")
    func preambleStaysOut() {
        let transcript = LLDBTranscript(stdout: Self.salidaReal)
        #expect(transcript.preamble.contains("was loaded"))
        #expect(transcript.sections.map(\.command) == ["target list", "image list -b"])
        let primera = try! #require(transcript.output(of: "target list"))
        #expect(!primera.contains("was loaded"))
        #expect(primera.hasPrefix("Current targets:"))
    }

    @Test("los avisos salen del preambulo, no de la salida")
    func warningsComeFromPreamble() {
        let transcript = LLDBTranscript(
            stdout: """
                warning: (arm64) /bin/raro no debug symbols in executable (-arch arm64)
                Core file 'x.core' (arm64) was loaded.
                (lldb) target list
                Current targets:
                """)
        #expect(transcript.warnings.count == 1)
        #expect(transcript.warnings[0].contains("no debug symbols"))
    }

    @Test("los atributos del target se leen de la linea del target")
    func readsTargetAttributes() {
        let transcript = LLDBTranscript(stdout: Self.salidaReal)
        let info = LoadTarget.info(from: transcript, binary: "/tmp/segfault")
        #expect(info.arch == "arm64-apple-macosx26.0.0")
        #expect(info.platform == "host")
        #expect(info.modules == 3)
        #expect(info.hasDebugInfo)
        #expect(info.warnings.isEmpty)
    }

    @Test("sin simbolos de depuracion lo dice, y no se lo inventa")
    func reportsMissingDebugInfo() {
        let transcript = LLDBTranscript(
            stdout: """
                warning: (arm64) /bin/ls no debug symbols in executable (-arch arm64)
                (lldb) target list
                Current targets:
                * target #0: /bin/ls ( arch=arm64-apple-macosx26.0.0, platform=host )
                (lldb) image list -b
                [  0] ls
                """)
        let info = LoadTarget.info(from: transcript, binary: "/bin/ls")
        #expect(info.hasDebugInfo == false)
        #expect(info.modules == 1)
    }

    @Test("una salida sin nada reconocible no inventa campos")
    func emptyOutputYieldsNothing() {
        let info = LoadTarget.info(from: LLDBTranscript(stdout: ""), binary: "/tmp/x")
        #expect(info.arch == nil)
        #expect(info.platform == nil)
        #expect(info.modules == 0)
    }

    @Test("un binario que no existe se rechaza antes de llamar a LLDB")
    func rejectsMissingBinary() {
        #expect(throws: LLDBError.self) { try LLDBTarget(binary: "/no/existe/binario") }
        #expect(throws: LLDBError.self) { try LLDBTarget(binary: "/tmp") }
    }

    @Test("los argumentos llevan el core delante y el binario al final")
    func buildsArguments() throws {
        let target = try LLDBTarget(binary: "/bin/ls")
        let conCore = target.arguments(running: ["bt", "frame variable"])
        #expect(conCore.prefix(2) == ["--batch", "--no-lldbinit"])
        #expect(conCore.suffix(2) == ["--", "/bin/ls"])
        #expect(conCore.contains("bt"))
        #expect(conCore.filter { $0 == "-o" }.count == 2)
    }
}
