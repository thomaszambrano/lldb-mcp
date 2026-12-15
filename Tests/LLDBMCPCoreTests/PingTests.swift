import Foundation
import MCP
import Testing

@testable import LLDBMCPCore

@Suite("Fase 0 — el servidor habla MCP")
struct PingTests {
    /// El criterio de cierre de la fase 0: un cliente descubre la herramienta y la llama.
    @Test("un cliente lista ping y lo invoca")
    func clientListsAndCallsPing() async throws {
        let server = await makeServer()
        let (clientTransport, serverTransport) = InMemoryTransport.makePair()
        try await server.start(transport: serverTransport)

        let client = Client(name: "lldb-mcp-tests", version: lldbMCPVersion)
        try await client.connect(transport: clientTransport)

        let tools = try await client.listTools().tools
        let names = tools.map(\.name)
        #expect(
            names == [
                "ping", "load_target", "load_core", "list_threads", "backtrace",
                "frame_variables", "read_memory", "disassemble",
            ])
        // La tesis del repo, como prueba y no como comentario: nada que evalue
        // expresiones o lance procesos esta en la superficie, y toda herramienta
        // se anuncia de solo lectura.
        #expect(!names.contains { $0.contains("expression") || $0.contains("call") })
        #expect(!names.contains { $0.contains("launch") || $0.contains("run") })
        #expect(tools.allSatisfy { $0.annotations.readOnlyHint == true })

        let result = try await client.callTool(name: "ping")
        #expect(result.isError == false)

        let structured = try #require(result.structuredContent?.objectValue)
        #expect(structured["ok"]?.boolValue == true)
        #expect(structured["server"]?.stringValue == "lldb-mcp")
        let version = try #require(structured["lldb_version"]?.stringValue)
        #expect(version.contains("lldb-"))

        await client.disconnect()
        await server.stop()
    }

    @Test("la version se saca de la primera linea, no del resto")
    func parsesVersionFromFirstLine() {
        let salida = """
            lldb-1703.0.236.21
            Apple Swift version 6.2.3 (swiftlang-6.2.3.3.21 clang-1700.6.3.2)
            """
        #expect(LLDBRunner.parseVersion(salida) == "lldb-1703.0.236.21")
        #expect(LLDBRunner.parseVersion("") == "desconocida")
    }

    @Test("un LLDB inexistente da un error legible, no una cadena vacia")
    func missingExecutableGivesReadableError() async {
        let runner = LLDBRunner(path: "/no/existe/lldb")
        await #expect(throws: LLDBError.self) {
            _ = try await runner.run(["--version"])
        }
        let error = LLDBError.executableNotFound(path: "/no/existe/lldb")
        #expect(error.errorDescription?.contains("/no/existe/lldb") == true)
    }

    @Test("un comando invalido de LLDB sale con error y se reporta")
    func invalidCommandReportsFailure() async throws {
        let runner = LLDBRunner(timeout: .seconds(30))
        guard FileManager.default.isExecutableFile(atPath: runner.path) else { return }
        let output = try await runner.capture(["--batch", "-o", "comando_que_no_existe"])
        #expect(output.exitCode != 0)
    }
}
