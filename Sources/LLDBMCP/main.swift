// lldb-mcp: servidor MCP sobre LLDB, por stdio.
//
// Lee JSON-RPC de la entrada estandar y escribe a la salida estandar, un mensaje
// por linea. Nada mas puede escribir en stdout: los diagnosticos van a stderr.

import Foundation
import LLDBMCPCore
import MCP

let server = await makeServer()
try await server.start(transport: StdioTransport())
do {
    // Vuelve cuando se cierra la entrada estandar; lanza si falla al leerla.
    try await server.waitUntilFinished()
} catch {
    FileHandle.standardError.write(Data("lldb-mcp: \(error)\n".utf8))
    exit(1)
}
