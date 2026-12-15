#!/usr/bin/env python3
"""Prueba de humo de lldb-mcp sobre stdio, sin frameworks de test.

Habla JSON-RPC contra el binario como lo haria un cliente MCP: initialize,
tools/list y tools/call. Existe porque los Command Line Tools no traen XCTest
ni swift-testing: en una maquina sin Xcode esto es lo unico que comprueba los
criterios de cierre.

    swift build && python3 scripts/smoke.py
    python3 scripts/smoke.py --target fixtures/segfault --core fixtures/segfault.core

`--target` y `--core` quedan aparte porque exigen un LLDB que sepa abrir un
Mach-O. El de
los Command Line Tools 26.2 sobre macOS 27 se cae con bus error al hacerlo, asi
que en esas maquinas la prueba se corre sin bandera y load_target lo valida la
CI.
"""

import json
import subprocess
import sys

PROTOCOL = "2025-11-25"


def send(proc, message):
    proc.stdin.write(json.dumps(message) + "\n")
    proc.stdin.flush()


def read_result(proc, request_id):
    while True:
        line = proc.stdout.readline()
        if not line:
            raise SystemExit("el servidor cerro la salida sin responder")
        message = json.loads(line)
        if message.get("id") != request_id:
            continue  # notificacion o respuesta de otro id
        if "error" in message:
            raise SystemExit(f"error del servidor: {message['error']}")
        return message["result"]


def call_tool(proc, request_id, name, arguments):
    send(proc, {"jsonrpc": "2.0", "id": request_id, "method": "tools/call",
                "params": {"name": name, "arguments": arguments}})
    return read_result(proc, request_id)


def main(binary, target, core):
    proc = subprocess.Popen(
        [binary],
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
        stderr=None,
        text=True,
    )
    try:
        send(proc, {
            "jsonrpc": "2.0", "id": 1, "method": "initialize",
            "params": {
                "protocolVersion": PROTOCOL,
                "capabilities": {},
                "clientInfo": {"name": "smoke", "version": "0.1.0"},
            },
        })
        info = read_result(proc, 1)["serverInfo"]
        send(proc, {"jsonrpc": "2.0", "method": "notifications/initialized"})

        send(proc, {"jsonrpc": "2.0", "id": 2, "method": "tools/list", "params": {}})
        tools = read_result(proc, 2)["tools"]
        names = [t["name"] for t in tools]

        call = call_tool(proc, 3, "ping", {})
        missing = call_tool(proc, 4, "load_target", {"binary": "/no/existe/binario"})

        # Validacion de argumentos: ocurre antes de invocar a LLDB, asi que esto
        # se comprueba igual en una maquina donde el depurador esta roto.
        rechazos = {
            "simbolo inyectado": call_tool(proc, 5, "disassemble",
                                           {"binary": "/bin/ls", "symbol": "foo; quit"}),
            "direccion invalida": call_tool(proc, 6, "read_memory",
                                            {"binary": "/bin/ls", "address": "0x10 --force"}),
            "limite fuera de rango": call_tool(proc, 7, "backtrace",
                                               {"binary": "/bin/ls", "limit": 10000}),
        }

        vivo = {}
        if target:
            base = {"binary": target}
            if core:
                base["core"] = core
                vivo["load_core"] = call_tool(proc, 10, "load_core",
                                              {"binary": target, "core": core})
            vivo["load_target"] = call_tool(proc, 11, "load_target", {"binary": target})
            vivo["list_threads"] = call_tool(proc, 12, "list_threads", base)
            vivo["backtrace"] = call_tool(proc, 13, "backtrace", {**base, "limit": 3})
            vivo["frame_variables"] = call_tool(proc, 14, "frame_variables", {**base, "frame": 0})
            vivo["read_memory"] = call_tool(proc, 15, "read_memory",
                                            {**base, "address": "$sp", "length": 32})
            # El tope de 8 KB se ejercita con la lectura mas grande que admite.
            vivo["read_memory_max"] = call_tool(proc, 17, "read_memory",
                                                {**base, "address": "$sp", "length": 2048})
            vivo["disassemble"] = call_tool(proc, 16, "disassemble",
                                            {**base, "symbol": "leer_valor"})
    finally:
        proc.stdin.close()
        proc.wait(timeout=10)

    checks = [
        (f"serverInfo = {info['name']} {info['version']}", info["name"] == "lldb-mcp"),
        (f"tools/list = {len(names)} herramientas",
         names == ["ping", "load_target", "load_core", "list_threads", "backtrace",
                   "frame_variables", "read_memory", "disassemble"]),
        ("ninguna evalua expresiones ni lanza procesos",
         not [n for n in names if any(p in n for p in ("expression", "call", "launch", "run"))]),
        ("todas se anuncian de solo lectura",
         all(t.get("annotations", {}).get("readOnlyHint") is True for t in tools)),
        ("ping sin isError", call.get("isError") is not True),
        ("ping devuelve structuredContent", "structuredContent" in call),
    ]
    structured = call.get("structuredContent", {})
    checks += [
        (f"lldb_version = {structured.get('lldb_version')!r}",
         str(structured.get("lldb_version", "")).startswith("lldb-")),
        (f"lldb_path = {structured.get('lldb_path')!r}", bool(structured.get("lldb_path"))),
        ("load_target exige `binary`",
         tools[1]["inputSchema"].get("required") == ["binary"]),
        ("un binario inexistente da isError, no un crudo de LLDB",
         missing.get("isError") is True and "existe" in json.dumps(missing)),
    ]
    checks += [(f"se rechaza: {motivo}", respuesta.get("isError") is True)
               for motivo, respuesta in rechazos.items()]

    for nombre, respuesta in vivo.items():
        checks.append((f"{nombre} sin isError", respuesta.get("isError") is not True))

    def datos(nombre):
        return vivo.get(nombre, {}).get("structuredContent") or {}

    if "load_target" in vivo:
        info = datos("load_target")
        checks += [
            (f"load_target arch = {info.get('arch')!r}",
             str(info.get("arch", "")).startswith(("arm64", "x86_64"))),
            (f"load_target modules = {info.get('modules')}", (info.get("modules") or 0) > 0),
            (f"load_target has_debug_info = {info.get('has_debug_info')}",
             info.get("has_debug_info") is True),
        ]

    if "load_core" in vivo:
        info = datos("load_core")
        checks += [
            (f"load_core loaded = {info.get('loaded')}", info.get("loaded") is True),
            (f"load_core stop_reason = {info.get('stop_reason')!r}",
             bool(info.get("stop_reason"))),
            (f"load_core senala segfault.c:{info.get('line')}",
             info.get("file") == "segfault.c"),
        ]

    if "backtrace" in vivo:
        info = datos("backtrace")
        frames = info.get("frames", [])
        simbolos = [f.get("symbol", "") for f in frames]
        checks += [
            (f"backtrace limit=3 devuelve {len(frames)} frames", len(frames) == 3),
            (f"backtrace recorta y lo dice (total={info.get('total')})",
             info.get("truncated") is True and info.get("total") is None),
            ("el frame 0 es leer_valor y esta marcado",
             simbolos and simbolos[0].startswith("leer_valor") and frames[0].get("selected")),
            ("el culpable, main, esta en la pila",
             any(s.startswith("main") for s in simbolos)),
        ]

    if "list_threads" in vivo:
        info = datos("list_threads")
        hilos = info.get("threads", [])
        checks.append((f"list_threads devuelve {len(hilos)} hilo(s) con tid",
                       bool(hilos) and bool(hilos[0].get("tid"))
                       and info.get("truncated") is False))

    if "frame_variables" in vivo:
        info = datos("frame_variables")
        nombres = [v.get("name") for v in info.get("variables", [])]
        checks.append((f"frame_variables = {nombres}", "m" in nombres and "indice" in nombres))

    # Fase 3: el tope es del servidor, asi que se comprueba desde fuera.
    for nombre, respuesta in vivo.items():
        tamano = len(json.dumps(respuesta.get("structuredContent") or {},
                                separators=(",", ":"), sort_keys=True).encode())
        checks.append((f"{nombre} cabe en 8 KB ({tamano} B)", tamano <= 8 * 1024))

    if "read_memory" in vivo:
        info = datos("read_memory")
        checks.append((f"read_memory devuelve {info.get('bytes')} bytes en hex",
                       info.get("bytes") == 32 and len(info.get("hex", "")) == 64))

    if "disassemble" in vivo:
        info = datos("disassemble")
        instrucciones = info.get("instructions", [])
        checks += [
            (f"disassemble leer_valor = {len(instrucciones)} instrucciones",
             len(instrucciones) > 5),
            ("marca la instruccion donde para",
             any(i.get("current") for i in instrucciones)),
        ]

    failed = 0
    for label, ok in checks:
        print(("  ok   " if ok else "  FALLA ") + label)
        failed += not ok
    print(f"\n{len(checks) - failed}/{len(checks)} comprobaciones pasan")
    return 1 if failed else 0


if __name__ == "__main__":
    args = sys.argv[1:]
    opciones = {}
    for bandera in ("--target", "--core"):
        if bandera in args:
            i = args.index(bandera)
            opciones[bandera] = args[i + 1]
            del args[i:i + 2]
    binary = args[0] if args else ".build/debug/lldb-mcp"
    sys.exit(main(binary, opciones.get("--target"), opciones.get("--core")))
