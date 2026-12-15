import Foundation
import MCP

public let lldbMCPVersion = "0.1.0"

/// Herramienta sin parametros. El SDK decodifica `arguments` ausentes como `{}`.
public struct NoArguments: Codable, Sendable {
    public init() {}
}

/// Lo que devuelve `ping`. Tipado, no texto suelto: la fase 3 exige que toda
/// herramienta responda JSON estructurado y esta es la primera.
public struct PingResult: Codable, Sendable {
    public let ok: Bool
    public let server: String
    public let serverVersion: String
    public let lldbPath: String
    public let lldbVersion: String

    enum CodingKeys: String, CodingKey {
        case ok, server
        case serverVersion = "server_version"
        case lldbPath = "lldb_path"
        case lldbVersion = "lldb_version"
    }
}

private let pingOutputSchema: Value = [
    "type": "object",
    "properties": [
        "ok": ["type": "boolean", "description": "El servidor respondio y LLDB es invocable"],
        "server": ["type": "string"],
        "server_version": ["type": "string"],
        "lldb_path": ["type": "string", "description": "El LLDB que usaran las demas herramientas"],
        "lldb_version": ["type": "string"],
    ],
    "required": ["ok", "server", "server_version", "lldb_path", "lldb_version"],
    "additionalProperties": false,
]

/// Construye el servidor con su superficie de herramientas.
///
/// `ping` y `load_target` se registran aqui; las seis de la fase 2, en
/// `registerDebuggingTools`.
public func makeServer(runner: LLDBRunner = LLDBRunner()) async -> Server {
    let server = Server(
        info: Implementation(name: "lldb-mcp", version: lldbMCPVersion, title: "LLDB MCP"),
        instructions: """
            Depuracion post-mortem acotada sobre LLDB. Las herramientas inspeccionan \
            un binario y un coredump; ninguna evalua expresiones ni ejecuta codigo \
            dentro del proceso depurado. Empieza por `ping` para confirmar que hay \
            un LLDB utilizable.
            """,
        capabilities: [.tools])

    await server.addTool(
        Tool(
            name: "ping",
            description:
                "Comprueba que el servidor responde y devuelve la version del LLDB que usara.",
            inputSchema: ["type": "object", "properties": [:], "additionalProperties": false],
            title: "Ping",
            annotations: [.readOnly(true), .idempotent(true), .openWorld(false)],
            outputSchema: pingOutputSchema),
        arguments: NoArguments.self,
        output: PingResult.self
    ) { _, _ in
        let output = try await runner.run(["--version"])
        return PingResult(
            ok: true,
            server: "lldb-mcp",
            serverVersion: lldbMCPVersion,
            lldbPath: runner.path,
            lldbVersion: LLDBRunner.parseVersion(output.stdout))
    }

    await server.addTool(
        Tool(
            name: "load_target",
            description: "Abre un binario con LLDB y describe lo que encontro: arquitectura, plataforma, "
                + "cuantos modulos carga y si trae informacion de depuracion. No deja nada "
                + "abierto: cada herramienta recibe su propio target.",
            inputSchema: [
                "type": "object",
                "properties": [
                    "binary": [
                        "type": "string",
                        "description": "Ruta al ejecutable que se quiere inspeccionar",
                    ]
                ],
                "required": ["binary"],
                "additionalProperties": false,
            ],
            title: "Abrir un binario",
            annotations: [.readOnly(true), .idempotent(true), .openWorld(false)],
            outputSchema: loadTargetOutputSchema),
        arguments: LoadTargetArguments.self,
        output: TargetInfo.self
    ) { argumentos, _ in
        let target = try LLDBTarget(binary: argumentos.binary)
        let transcript = try await runner.execute(LoadTarget.commands, on: target)
        return LoadTarget.info(from: transcript, binary: target.binary)
    }

    await registerDebuggingTools(on: server, runner: runner)

    return server
}

private let loadTargetOutputSchema: Value = [
    "type": "object",
    "properties": [
        "binary": ["type": "string"],
        "arch": ["type": ["string", "null"]],
        "platform": ["type": ["string", "null"]],
        "modules": ["type": "integer", "description": "Modulos que LLDB cargo con el binario"],
        "has_debug_info": ["type": "boolean"],
        "warnings": [
            "type": "array", "items": ["type": "string"],
            "description": "Avisos que dio LLDB al abrirlo",
        ],
    ],
    "required": ["binary", "modules", "has_debug_info", "warnings"],
    "additionalProperties": false,
]
