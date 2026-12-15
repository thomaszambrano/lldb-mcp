#!/usr/bin/env python3
"""Prueba de humo de lldb-mcp sobre stdio, sin frameworks de test.

Habla JSON-RPC contra el binario como lo haria un cliente MCP: initialize,
tools/list y tools/call. Existe porque los Command Line Tools no traen XCTest
ni swift-testing: en una maquina sin Xcode esto es lo unico que comprueba los
criterios de cierre.

    swift build && python3 scripts/smoke.py
    python3 scripts/smoke.py --target fixtures/segfault   # ejercita load_target

`--target` queda aparte porque exige un LLDB que sepa abrir un Mach-O. El de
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


def main(binary, target):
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
        loaded = call_tool(proc, 4, "load_target", {"binary": target}) if target else None
        missing = call_tool(proc, 5, "load_target", {"binary": "/no/existe/binario"})
    finally:
        proc.stdin.close()
        proc.wait(timeout=10)

    checks = [
        (f"serverInfo = {info['name']} {info['version']}", info["name"] == "lldb-mcp"),
        (f"tools/list = {names}", names == ["ping", "load_target"]),
        ("ping sin isError", call.get("isError") is not True),
        ("ping devuelve structuredContent", "structuredContent" in call),
    ]
    structured = call.get("structuredContent", {})
    checks += [
        (f"lldb_version = {structured.get('lldb_version')!r}",
         str(structured.get("lldb_version", "")).startswith("lldb-")),
        (f"lldb_path = {structured.get('lldb_path')!r}", bool(structured.get("lldb_path"))),
        ("annotations.readOnlyHint", tools[0].get("annotations", {}).get("readOnlyHint") is True),
        ("load_target exige `binary`",
         tools[1]["inputSchema"].get("required") == ["binary"]),
        ("un binario inexistente da isError, no un crudo de LLDB",
         missing.get("isError") is True and "existe" in json.dumps(missing)),
    ]

    if loaded is not None:
        info = loaded.get("structuredContent", {})
        checks += [
            (f"load_target sin isError", loaded.get("isError") is not True),
            (f"load_target arch = {info.get('arch')!r}",
             str(info.get("arch", "")).startswith(("arm64", "x86_64"))),
            (f"load_target modules = {info.get('modules')}", (info.get("modules") or 0) > 0),
            (f"load_target has_debug_info = {info.get('has_debug_info')}",
             info.get("has_debug_info") is True),
        ]

    failed = 0
    for label, ok in checks:
        print(("  ok   " if ok else "  FALLA ") + label)
        failed += not ok
    print(f"\n{len(checks) - failed}/{len(checks)} comprobaciones pasan")
    return 1 if failed else 0


if __name__ == "__main__":
    args = sys.argv[1:]
    target = None
    if "--target" in args:
        i = args.index("--target")
        target = args[i + 1]
        del args[i:i + 2]
    binary = args[0] if args else ".build/debug/lldb-mcp"
    sys.exit(main(binary, target))
