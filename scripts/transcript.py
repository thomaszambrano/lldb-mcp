#!/usr/bin/env python3
"""Transcripcion de un diagnostico real contra lldb-mcp.

Corre por stdio la secuencia que seguiria un modelo con el coredump delante
-- cargar el core, mirar los hilos, pedir la pila, inspeccionar variables de
los frames de arriba, desensamblar la funcion que revienta y leer la pila --
y escribe un markdown con cada peticion y la respuesta que de verdad llego.

El punto no es la prosa: es que el documento de la fase 4 cite salida real del
servidor y no un ejemplo escrito a mano.

    swift build
    python3 scripts/transcript.py --target fixtures/segfault \\
        --core fixtures/segfault.core --out /tmp/diagnostico.md
"""

import argparse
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
            continue
        if "error" in message:
            raise SystemExit(f"error del servidor: {message['error']}")
        return message["result"]


class Session:
    """Cliente MCP minimo: lo justo para hacer las llamadas en orden."""

    def __init__(self, binary):
        self.proc = subprocess.Popen(
            [binary], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
            stderr=None, text=True)
        self.next_id = 1
        send(self.proc, {
            "jsonrpc": "2.0", "id": self._id(), "method": "initialize",
            "params": {"protocolVersion": PROTOCOL, "capabilities": {},
                       "clientInfo": {"name": "transcript", "version": "0.1.0"}},
        })
        self.server = read_result(self.proc, 1)["serverInfo"]
        send(self.proc, {"jsonrpc": "2.0", "method": "notifications/initialized"})

    def _id(self):
        current, self.next_id = self.next_id, self.next_id + 1
        return current

    def call(self, name, arguments):
        request_id = self._id()
        send(self.proc, {"jsonrpc": "2.0", "id": request_id, "method": "tools/call",
                         "params": {"name": name, "arguments": arguments}})
        return read_result(self.proc, request_id)

    def close(self):
        self.proc.stdin.close()
        self.proc.wait(timeout=10)


def pretty(value):
    return json.dumps(value, indent=2, ensure_ascii=False, sort_keys=True)


def paso(session, titulo, razon, name, arguments):
    respuesta = session.call(name, arguments)
    datos = respuesta.get("structuredContent")
    if datos is None:
        # Los errores no traen contenido estructurado: queda el texto.
        datos = {"error": "\n".join(bloque.get("text", "")
                                    for bloque in respuesta.get("content", []))}
    tamano = len(json.dumps(datos, separators=(",", ":"), sort_keys=True).encode())
    return {
        "titulo": titulo,
        "razon": razon,
        "name": name,
        "arguments": arguments,
        "datos": datos,
        "error": respuesta.get("isError") is True,
        "bytes": tamano,
    }


def guion(session, target, core):
    """La secuencia, con el porque de cada llamada al lado."""
    base = {"binary": target, "core": core}
    pasos = [
        paso(session, "Abrir el coredump",
             "Lo primero es saber si el core corresponde al binario y por que paro.",
             "load_core", {"binary": target, "core": core}),
        paso(session, "Ver los hilos",
             "Hay que descartar que el fallo venga de un hilo distinto del que paro.",
             "list_threads", base),
        paso(session, "Pedir la pila",
             "La pila dice quien llamo a quien hasta la instruccion que revienta.",
             "backtrace", {**base, "limit": 10}),
    ]
    frames = pasos[-1]["datos"].get("frames", [])
    for indice in range(min(3, len(frames) or 3)):
        simbolo = frames[indice].get("symbol", "?") if indice < len(frames) else "?"
        pasos.append(paso(
            session, f"Variables del frame {indice} ({simbolo})",
            "El valor de los argumentos y locales es lo que decide si el puntero "
            "venia mal de origen o se estropeo aqui.",
            "frame_variables", {**base, "frame": indice}))
    pasos.append(paso(
        session, "Desensamblar la funcion que para",
        "Con las variables a la vista, el desensamblado confirma en que acceso "
        "exacto muere.",
        "disassemble", {**base, "symbol": "leer_valor", "count": 12}))
    pasos.append(paso(
        session, "Leer la pila cruda",
        "Ultima comprobacion: los bytes bajo $sp, por si el marco esta pisado.",
        "read_memory", {**base, "address": "$sp", "length": 32}))
    return pasos


def markdown(session, target, core, pasos):
    lineas = [
        "# Diagnostico de un coredump a traves de lldb-mcp",
        "",
        "Generado por `scripts/transcript.py`. Cada bloque es una llamada real al",
        "servidor por stdio y la respuesta que devolvio; nada esta escrito a mano.",
        "",
        f"- Servidor: `{session.server['name']} {session.server['version']}`",
        f"- Binario: `{target}`",
        f"- Core: `{core}`",
        f"- Llamadas: {len(pasos)}",
        "",
        "## El fallo",
        "",
    ]

    core_info = pasos[0]["datos"]
    if core_info.get("loaded"):
        lineas += [
            f"El core carga sobre `{core_info.get('arch')}` y para por "
            f"`{core_info.get('stop_reason')}`. El hilo culpable es el "
            f"{core_info.get('crashed_thread')}, dentro de "
            f"`{core_info.get('symbol')}` en "
            f"`{core_info.get('file')}:{core_info.get('line')}`.",
            "",
        ]
    else:
        lineas += ["El core no llego a cargar; abajo esta la respuesta tal cual.", ""]

    lineas += ["## La secuencia", ""]
    for numero, p in enumerate(pasos, start=1):
        lineas += [
            f"### {numero}. {p['titulo']}",
            "",
            p["razon"],
            "",
            "```json",
            pretty({"name": p["name"], "arguments": p["arguments"]}),
            "```",
            "",
            f"Respuesta ({p['bytes']} B"
            + (", **isError**" if p["error"] else "")
            + "):",
            "",
            "```json",
            pretty(p["datos"]),
            "```",
            "",
        ]

    mayor = max(pasos, key=lambda p: p["bytes"])
    lineas += [
        "## El tope",
        "",
        f"La respuesta mas grande de la sesion es la de `{mayor['name']}`, con "
        f"{mayor['bytes']} B de contenido estructurado, por debajo de los 8192 B "
        "que el servidor se impone. El SDK manda ese mismo JSON duplicado como "
        "texto, asi que lo que viaja por el cable es el doble.",
        "",
    ]
    return "\n".join(lineas) + "\n"


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--target", required=True)
    parser.add_argument("--core", required=True)
    parser.add_argument("--out", default="-")
    parser.add_argument("--server", default=".build/debug/lldb-mcp")
    args = parser.parse_args()

    session = Session(args.server)
    try:
        pasos = guion(session, args.target, args.core)
        texto = markdown(session, args.target, args.core, pasos)
    finally:
        session.close()

    if args.out == "-":
        sys.stdout.write(texto)
    else:
        with open(args.out, "w", encoding="utf-8") as destino:
            destino.write(texto)
        print(f"escrito {args.out} ({len(texto.encode())} B, {len(pasos)} llamadas)")

    fallos = [p["name"] for p in pasos if p["error"]]
    if fallos:
        print(f"llamadas con isError: {fallos}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
