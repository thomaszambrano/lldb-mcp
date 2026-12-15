import Foundation
import MCP

/// Las seis herramientas de la fase 2.
///
/// Todas reciben el target en sus parametros, no de una sesion abierta: ver
/// `LLDBTarget`. Todas son de solo lectura y ninguna evalua expresiones.
func registerDebuggingTools(on server: Server, runner: LLDBRunner) async {
    await server.addTool(
        Tool(
            name: "load_core",
            description: "Abre un coredump junto a su binario y confirma que casan: arquitectura, "
                + "cuantos hilos hay, cual fallo y donde estaba parado. La razon de parada se "
                + "devuelve literal, como la escribe LLDB.",
            inputSchema: schema(
                [
                    "binary": property("Ruta al ejecutable que produjo el coredump"),
                    "core": property("Ruta al coredump"),
                ], required: ["binary", "core"]),
            title: "Abrir un coredump",
            annotations: [.readOnly(true), .idempotent(true), .openWorld(false)],
            outputSchema: loadCoreOutputSchema),
        arguments: LoadCoreArguments.self,
        output: CoreInfo.self
    ) { argumentos, _ in
        let target = try LLDBTarget(binary: argumentos.binary, core: argumentos.core)
        return LoadCore.info(
            from: try await runner.execute(LoadCore.commands, on: target), target: target)
    }

    await server.addTool(
        Tool(
            name: "list_threads",
            description: "Lista los hilos del proceso o del coredump con su posicion y, si pararon "
                + "por algo, su razon de parada.",
            inputSchema: schema(targetProperties, required: ["binary"]),
            title: "Listar hilos",
            annotations: [.readOnly(true), .idempotent(true), .openWorld(false)],
            outputSchema: [
                "type": "object",
                "properties": [
                    "threads": ["type": "array", "items": threadSchema],
                    "shown": ["type": "integer"],
                    "total": ["type": ["integer", "null"]],
                    "truncated": ["type": "boolean"],
                ],
                "required": ["threads", "shown", "truncated"],
                "additionalProperties": false,
            ]),
        arguments: ThreadsArguments.self,
        output: ThreadsResult.self
    ) { argumentos, _ in
        let target = try LLDBTarget(binary: argumentos.binary, core: argumentos.core)
        let transcript = try await runner.execute(Threads.commands, on: target)
        let threads = Threads.parse(transcript.output(of: Threads.commands[0]) ?? "")
        return Budget.fit(ThreadsResult(threads: threads))
    }

    await server.addTool(
        Tool(
            name: "backtrace",
            description: "Devuelve la pila del hilo parado: indice, funcion, archivo y linea de cada "
                + "frame. El frame marcado como `selected` es donde esta parado el hilo; la causa "
                + "del fallo suele estar mas arriba.",
            inputSchema: schema(
                targetProperties.merging([
                    "limit": [
                        "type": "integer", "minimum": 1, "maximum": .int(Backtrace.maxLimit),
                        "description": "Cuantos frames devolver (por defecto \(Backtrace.defaultLimit))",
                    ]
                ]) { a, _ in a },
                required: ["binary"]),
            title: "Pila de llamadas",
            annotations: [.readOnly(true), .idempotent(true), .openWorld(false)],
            outputSchema: [
                "type": "object",
                "properties": [
                    "thread": ["type": ["integer", "null"]],
                    "stop_reason": ["type": ["string", "null"]],
                    "frames": ["type": "array", "items": frameSchema],
                    "shown": ["type": "integer"],
                    "total": [
                        "type": ["integer", "null"],
                        "description": "Nulo cuando la pila venia cortada: entonces no se sabe",
                    ],
                    "truncated": ["type": "boolean"],
                ],
                "required": ["frames", "shown", "truncated"],
                "additionalProperties": false,
            ]),
        arguments: BacktraceArguments.self,
        output: BacktraceResult.self
    ) { argumentos, _ in
        let limit = try Arguments.bounded(
            argumentos.limit, default: Backtrace.defaultLimit, 1...Backtrace.maxLimit, name: "limit")
        let target = try LLDBTarget(binary: argumentos.binary, core: argumentos.core)
        return Budget.fit(
            Backtrace.result(
                from: try await runner.execute(Backtrace.commands(limit: limit), on: target),
                limit: limit))
    }

    await server.addTool(
        Tool(
            name: "frame_variables",
            description: "Variables locales y argumentos de un frame, con sus tipos, tal y como los "
                + "imprime LLDB. No evalua nada: solo lee lo que el depurador ya sabe.",
            inputSchema: schema(
                targetProperties.merging([
                    "frame": [
                        "type": "integer", "minimum": 0, "maximum": .int(Variables.maxFrame),
                        "description": "Indice del frame, como lo numera `backtrace` (por defecto 0)",
                    ]
                ]) { a, _ in a },
                required: ["binary"]),
            title: "Variables de un frame",
            annotations: [.readOnly(true), .idempotent(true), .openWorld(false)],
            outputSchema: [
                "type": "object",
                "properties": [
                    "frame": ["type": "integer"],
                    "symbol": ["type": ["string", "null"]],
                    "file": ["type": ["string", "null"]],
                    "line": ["type": ["integer", "null"]],
                    "variables": [
                        "type": "array",
                        "items": [
                            "type": "object",
                            "properties": [
                                "name": ["type": "string"],
                                "type": ["type": ["string", "null"]],
                                "value": ["type": "string"],
                            ],
                            "required": ["name", "value"],
                            "additionalProperties": false,
                        ],
                    ],
                    "shown": ["type": "integer"],
                    "total": ["type": ["integer", "null"]],
                    "truncated": ["type": "boolean"],
                ],
                "required": ["frame", "variables", "shown", "truncated"],
                "additionalProperties": false,
            ]),
        arguments: FrameVariablesArguments.self,
        output: FrameVariablesResult.self
    ) { argumentos, _ in
        let frame = try Arguments.bounded(
            argumentos.frame, default: 0, 0...Variables.maxFrame, name: "frame")
        let target = try LLDBTarget(binary: argumentos.binary, core: argumentos.core)
        return Budget.fit(
            Variables.result(
                from: try await runner.execute(Variables.commands(frame: frame), on: target),
                frame: frame))
    }

    await server.addTool(
        Tool(
            name: "read_memory",
            description: "Lee memoria del proceso o del coredump y la devuelve en hexadecimal y como "
                + "texto. La direccion puede ser hexadecimal, decimal, o un registro como $sp.",
            inputSchema: schema(
                targetProperties.merging([
                    "address": property("Direccion: 0x100000658, 4294968920, o un registro como $sp"),
                    "length": [
                        "type": "integer", "minimum": 1, "maximum": .int(Memory.maxLength),
                        "description": "Cuantos bytes leer (por defecto \(Memory.defaultLength))",
                    ],
                ]) { a, _ in a },
                required: ["binary", "address"]),
            title: "Leer memoria",
            annotations: [.readOnly(true), .idempotent(true), .openWorld(false)],
            outputSchema: [
                "type": "object",
                "properties": [
                    "address": ["type": "string"],
                    "requested": ["type": "integer"],
                    "bytes": ["type": "integer"],
                    "hex": ["type": "string"],
                    "ascii": ["type": "string"],
                    "truncated": ["type": "boolean"],
                ],
                "required": ["address", "requested", "bytes", "hex", "ascii", "truncated"],
                "additionalProperties": false,
            ]),
        arguments: ReadMemoryArguments.self,
        output: MemoryResult.self
    ) { argumentos, _ in
        let address = try Arguments.address(argumentos.address)
        let length = try Arguments.bounded(
            argumentos.length, default: Memory.defaultLength, 1...Memory.maxLength, name: "length")
        let target = try LLDBTarget(binary: argumentos.binary, core: argumentos.core)
        return Budget.fit(
            try Memory.result(
                from: try await runner.execute(
                    Memory.commands(address: address, length: length), on: target),
                address: address, length: length))
    }

    await server.addTool(
        Tool(
            name: "disassemble",
            description: "Desensambla una funcion por nombre, o un tramo a partir de una direccion. "
                + "La instruccion marcada como `current` es donde esta parado el proceso.",
            inputSchema: schema(
                targetProperties.merging([
                    "symbol": property("Nombre de la funcion, p. ej. leer_valor"),
                    "address": property("Direccion desde la que desensamblar, si no se da `symbol`"),
                    "count": [
                        "type": "integer", "minimum": 1, "maximum": .int(Disassembly.maxCount),
                        "description": "Cuantas instrucciones devolver (por defecto \(Disassembly.defaultCount))",
                    ],
                ]) { a, _ in a },
                required: ["binary"]),
            title: "Desensamblar",
            annotations: [.readOnly(true), .idempotent(true), .openWorld(false)],
            outputSchema: [
                "type": "object",
                "properties": [
                    "function": ["type": ["string", "null"]],
                    "instructions": [
                        "type": "array",
                        "items": [
                            "type": "object",
                            "properties": [
                                "address": ["type": "string"],
                                "offset": ["type": ["integer", "null"]],
                                "mnemonic": ["type": "string"],
                                "operands": ["type": ["string", "null"]],
                                "current": ["type": "boolean"],
                            ],
                            "required": ["address", "mnemonic", "current"],
                            "additionalProperties": false,
                        ],
                    ],
                    "shown": ["type": "integer"],
                    "total": ["type": "integer"],
                    "truncated": ["type": "boolean"],
                ],
                "required": ["instructions", "shown", "total", "truncated"],
                "additionalProperties": false,
            ]),
        arguments: DisassembleArguments.self,
        output: DisassemblyResult.self
    ) { argumentos, _ in
        let count = try Arguments.bounded(
            argumentos.count, default: Disassembly.defaultCount, 1...Disassembly.maxCount,
            name: "count")
        let commands = try Disassembly.commands(
            symbol: argumentos.symbol, address: argumentos.address, count: count)
        let target = try LLDBTarget(binary: argumentos.binary, core: argumentos.core)
        return Budget.fit(
            Disassembly.result(
                from: try await runner.execute(commands, on: target), command: commands[0],
                count: count))
    }
}

private func property(_ description: String) -> Value {
    ["type": "string", "description": .string(description)]
}

private func schema(_ properties: [String: Value], required: [String]) -> Value {
    [
        "type": "object",
        "properties": .object(properties),
        "required": .array(required.map { .string($0) }),
        "additionalProperties": false,
    ]
}

private let targetProperties: [String: Value] = [
    "binary": property("Ruta al ejecutable"),
    "core": property("Ruta al coredump, si se inspecciona uno"),
]

private let frameSchema: Value = [
    "type": "object",
    "properties": [
        "index": ["type": "integer"],
        "selected": ["type": "boolean"],
        "pc": ["type": ["string", "null"]],
        "module": ["type": ["string", "null"]],
        "symbol": ["type": ["string", "null"]],
        "file": ["type": ["string", "null"]],
        "line": ["type": ["integer", "null"]],
        "column": ["type": ["integer", "null"]],
    ],
    "required": ["index", "selected"],
    "additionalProperties": false,
]

private let threadSchema: Value = [
    "type": "object",
    "properties": [
        "index": ["type": "integer"],
        "selected": ["type": "boolean"],
        "tid": ["type": ["string", "null"]],
        "stop_reason": ["type": ["string", "null"]],
        "pc": ["type": ["string", "null"]],
        "module": ["type": ["string", "null"]],
        "symbol": ["type": ["string", "null"]],
        "file": ["type": ["string", "null"]],
        "line": ["type": ["integer", "null"]],
    ],
    "required": ["index", "selected"],
    "additionalProperties": false,
]

private let loadCoreOutputSchema: Value = [
    "type": "object",
    "properties": [
        "binary": ["type": "string"],
        "core": ["type": "string"],
        "loaded": ["type": "boolean"],
        "arch": ["type": ["string", "null"]],
        "stop_reason": [
            "type": ["string", "null"],
            "description": "Literal de LLDB. El mismo fallo se llama distinto leido en vivo o desde el core.",
        ],
        "threads": ["type": "integer"],
        "crashed_thread": ["type": ["integer", "null"]],
        "symbol": ["type": ["string", "null"]],
        "file": ["type": ["string", "null"]],
        "line": ["type": ["integer", "null"]],
        "warnings": ["type": "array", "items": ["type": "string"]],
    ],
    "required": ["binary", "core", "loaded", "threads", "warnings"],
    "additionalProperties": false,
]
