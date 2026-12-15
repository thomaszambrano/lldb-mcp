#!/usr/bin/env python3
"""Prueba de humo de lldb-mcp sobre stdio, sin frameworks de test.

Habla JSON-RPC contra el binario como lo haria un cliente MCP: initialize,
tools/list y tools/call de `ping`. Existe porque los Command Line Tools no
traen XCTest ni swift-testing: en una maquina sin Xcode esto es lo unico que
comprueba el criterio de cierre de la fase 0.

    swift build && python3 scripts/smoke.py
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


def main(binary):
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

        send(proc, {"jsonrpc": "2.0", "id": 3, "method": "tools/call",
                    "params": {"name": "ping", "arguments": {}}})
        call = read_result(proc, 3)
    finally:
        proc.stdin.close()
        proc.wait(timeout=10)

    checks = [
        (f"serverInfo = {info['name']} {info['version']}", info["name"] == "lldb-mcp"),
        (f"tools/list = {names}", names == ["ping"]),
        ("ping sin isError", call.get("isError") is not True),
        ("ping devuelve structuredContent", "structuredContent" in call),
    ]
    structured = call.get("structuredContent", {})
    checks += [
        (f"lldb_version = {structured.get('lldb_version')!r}",
         str(structured.get("lldb_version", "")).startswith("lldb-")),
        (f"lldb_path = {structured.get('lldb_path')!r}", bool(structured.get("lldb_path"))),
        ("annotations.readOnlyHint", tools[0].get("annotations", {}).get("readOnlyHint") is True),
    ]

    failed = 0
    for label, ok in checks:
        print(("  ok   " if ok else "  FALLA ") + label)
        failed += not ok
    print(f"\n{len(checks) - failed}/{len(checks)} comprobaciones pasan")
    return 1 if failed else 0


if __name__ == "__main__":
    binary = sys.argv[1] if len(sys.argv) > 1 else ".build/debug/lldb-mcp"
    sys.exit(main(binary))
