# lldb-mcp — Servidor MCP para LLDB, en Swift

Repo sugerido: `thomaszambrano/lldb-mcp`

**Qué es.** Un servidor MCP escrito en Swift que le da a un modelo acceso a un depurador
a través de herramientas acotadas, en vez de acceso libre. El modelo puede inspeccionar
un binario y un coredump —pila, registros, memoria, desensamblado— pero no puede ejecutar
código arbitrario dentro del proceso depurado.

**La pregunta que responde.** ¿Qué superficie de herramientas necesita un modelo para
diagnosticar un fallo sin que le demos una shell? Es la misma decisión que tomaste en el
agente de F1, aplicada a depuración.

---

## Fase 0 — Esqueleto que habla MCP (≈1 h)

Objetivo: un servidor que un cliente MCP descubre y al que le puede llamar una herramienta trivial.

- `swift package init --type executable`, nombre `lldb-mcp`.
- Dependencia: `https://github.com/modelcontextprotocol/swift-sdk`.
- Transporte stdio. Registra una sola herramienta `ping` que devuelva la versión de LLDB
  (`lldb --version`).
- Criterio de cierre: conectas el servidor a Claude Code (o a cualquier cliente MCP),
  listas herramientas y `ping` responde.

Si la fase 0 no cierra, nada más importa. No sigas hasta que responda.

---

## Fase 1 — Envoltura de LLDB (≈1,5 h)

Objetivo: poder ejecutar un comando de LLDB desde Swift y recuperar su salida.

- Un tipo `LLDBSession` que lanza `lldb` como subproceso con `Foundation.Process`,
  escribe comandos por stdin y lee stdout.
- **Decisión de diseño que debes documentar:** sesión persistente contra invocación
  por llamada (`lldb --batch -o "<cmd>"`). La persistente es más rápida y mantiene estado;
  la de una sola vez es trivialmente reproducible y no se corrompe. Empieza por `--batch`,
  que funciona siempre, y anota en el README por qué.
- Manejo de errores: LLDB fallando debe devolver un error MCP legible, no una cadena vacía.
- Criterio de cierre: una herramienta `lldb_version` y otra `load_target(binary:)` funcionan.

---

## Fase 2 — La superficie de herramientas (≈2 h)

Las seis que importan. Cada una con parámetros tipados, no una cadena libre:

| Herramienta | Parámetros | Devuelve |
|---|---|---|
| `load_core` | `binary`, `core` | confirmación, señal que causó el fallo |
| `backtrace` | `limit` | frames: índice, función, archivo, línea |
| `frame_variables` | `frame` | variables locales y argumentos de ese frame |
| `read_memory` | `address`, `length` | bytes, en hex y ASCII |
| `disassemble` | `symbol` o `address`, `count` | instrucciones |
| `list_threads` | — | hilos y su estado |

**Lo que deliberadamente NO expones:** `expression`, `call`, `process launch`. Evaluar
expresiones ejecuta código dentro del proceso depurado. Esa exclusión es la tesis del repo
y va en el README en un párrafo propio, no en un comentario.

---

## Fase 3 — Acotar la salida (≈1,5 h)

Esta es la fase que separa un juguete de una herramienta. Un `disassemble` sin límites
devuelve 40.000 caracteres y envenena el contexto del modelo.

- Todo devuelve **JSON estructurado**, no el texto crudo de LLDB.
- Límite duro por respuesta (empieza en 8 KB). Si se excede, truncas y lo dices
  explícitamente en el payload: `"truncated": true, "shown": 40, "total": 312`.
- `backtrace` por defecto 20 frames, `read_memory` máximo 1 KB por llamada.
- Criterio de cierre: ninguna herramienta puede devolver más de 8 KB, probado con un test.

---

## Fase 4 — Pruebas y demostración (≈1,5 h)

- Un programa C mínimo en `fixtures/` que revienta con desreferencia nula. Compilado
  con `-g -O0`, genera core.
- Tests con `swift-testing` o XCTest: cada herramienta contra ese core, verificando
  que `backtrace` encuentra la función culpable.
- En el README: **una transcripción real** de un modelo diagnosticando ese fallo con tus
  herramientas. Eso es lo que convence, no la lista de features.
- `.github/workflows/ci.yml`: build + tests en macOS.

---

## Cierre del día

README con: qué es, la decisión de no exponer evaluación de expresiones y por qué,
la tabla de herramientas, la transcripción, y cómo conectarlo a un cliente MCP.
