# lldb-mcp — un depurador para un modelo, sin darle una shell

[![CI](https://github.com/thomaszambrano/lldb-mcp/actions/workflows/ci.yml/badge.svg)](https://github.com/thomaszambrano/lldb-mcp/actions/workflows/ci.yml)

Servidor MCP escrito en Swift que le da a un modelo acceso a LLDB **a través de
herramientas acotadas**, no acceso libre. El modelo puede inspeccionar un binario y
un coredump —pila, registros, memoria, desensamblado— pero no puede ejecutar código
dentro del proceso depurado.

La pregunta que responde: *¿qué superficie de herramientas necesita un modelo para
diagnosticar un fallo sin que le demos una shell?*

## Lo que deliberadamente no se expone

`expression`, `call` y `process launch` **no** van a ser herramientas, ni ahora ni
después. Evaluar una expresión en LLDB compila y ejecuta código dentro del proceso
depurado: es una shell con otro nombre, y con el agravante de que corre dentro del
programa que estás investigando. Un servidor que expone `expression` no es un
depurador acotado, es ejecución arbitraria con un esquema JSON delante. La
inspección post-mortem —pila, variables de un frame, memoria, desensamblado— cubre
el diagnóstico de un fallo sin esa concesión, y esa es la tesis de este repo.

## Estado

| Fase | Qué | Estado |
|---|---|---|
| 0 | Esqueleto que habla MCP, herramienta `ping` | **cerrada** |
| 1 | Envoltura de LLDB (`load_target`) | **cerrada** |
| 2 | Las seis herramientas (`load_core`, `backtrace`, `frame_variables`, `read_memory`, `disassemble`, `list_threads`) | **cerrada** |
| 3 | Salida acotada: JSON estructurado, tope duro de 8 KB | **cerrada** |
| 4 | Fixture que revienta, pruebas y transcripción real | **cerrada** |

El plan completo, con los criterios de cierre de cada fase, está en
[`PLAN_lldb-mcp-swift.md`](PLAN_lldb-mcp-swift.md).

La fase 4 está contada en [`docs/fase-4-diagnostico.md`](docs/fase-4-diagnostico.md):
el fallo del fixture diagnosticado con ocho llamadas de solo lectura, citando la
sesión real de [`docs/transcripcion.md`](docs/transcripcion.md). También dice las tres
cosas que la transcripción deja ver y que siguen sin resolverse.

## Requisitos

- **Swift 6.2.3 o posterior** (lo exige el SDK de MCP, que además pide macOS 15+).
- **Command Line Tools 27.3 o posteriores**, o Xcode equivalente.

Combinación verificada en CI: macOS 26.7.3, Swift 6.3.3, **lldb-2100.0.17.203**.

Sobre lo segundo, y es el contraste que lo deja claro: con los CLT **26.2** sobre **macOS 27.2**, `/usr/bin/lldb`
(lldb-1703.0.236.21) **se cae con bus error en cuanto hace `target create`**, contra
cualquier Mach-O, incluido `/bin/ls` —desbordamiento de pila por recursión en
`ParseTrieEntries` mientras parsea la tabla de símbolos. Un LLDB una generación por
detrás del sistema no puede leer sus binarios. `ping` sigue respondiendo porque
`lldb --version` no abre ningún target; todo lo demás no funcionaría. Si ves un
`Bus error: 10`, actualiza las herramientas antes de buscar el fallo en otro lado:

```bash
softwareupdate --list
sudo softwareupdate --install "Command Line Tools for Xcode 27.3-27.3"
```

## Construir y comprobar

```bash
swift build
python3 scripts/smoke.py          # habla JSON-RPC contra el binario, 13 comprobaciones
python3 scripts/smoke.py --target fixtures/segfault --core fixtures/segfault.core
python3 scripts/transcript.py --target fixtures/segfault \
    --core fixtures/segfault.core --out diagnostico.md
```

`scripts/smoke.py` existe porque los Command Line Tools **no traen XCTest ni
swift-testing**: en una máquina sin Xcode es lo único que comprueba los criterios de
cierre de extremo a extremo. `--target` y `--core` quedan detrás de banderas porque ejercitar las
herramientas de verdad exige un LLDB capaz de abrir un Mach-O; en la CI se corre con
ellas, y ahí la prueba de humo pasa de 13 comprobaciones a 44. Las pruebas de `Tests/` usan
`swift-testing` y necesitan Xcode instalado (`swift test`).

`scripts/transcript.py` corre la secuencia que seguiría un modelo con el coredump
delante —abrir el core, mirar los hilos, pedir la pila, inspeccionar las variables de
los tres frames de arriba, desensamblar la función que revienta, leer la pila cruda— y
escribe un markdown con cada petición y la respuesta que de verdad llegó. La CI lo corre
en cada ejecución y sube `diagnostico.md` como artefacto, para que el documento de la
fase 4 cite salida real y no un ejemplo escrito a mano.

## Conectarlo a un cliente MCP

Transporte stdio, un mensaje JSON-RPC por línea. Para Claude Code, desde la raíz del
repo:

```bash
swift build
claude mcp add lldb -- "$(pwd)/.build/debug/lldb-mcp"
```

O a mano, en la configuración del cliente:

```json
{
  "mcpServers": {
    "lldb": { "command": "/ruta/al/repo/.build/debug/lldb-mcp" }
  }
}
```

Nada más que el protocolo puede escribir en la salida estándar; los diagnósticos van
a `stderr`.

## El fixture

`fixtures/segfault.c` revienta a propósito, con una causa documentada y
verificada contra el reporte de caída de macOS: SIGSEGV leyendo la dirección
**0x8** —no 0x0, porque `valor` está ocho bytes dentro del struct— y la causa
real un frame más arriba de donde revienta, en el `main` que nunca asigna
`mediciones`. Distinguir la víctima del culpable es justo lo que se le va a
pedir al modelo.

```bash
make -C fixtures        # compila y genera el .dSYM
fixtures/make-core.sh   # escribe fixtures/segfault.core
```

En macOS el volcado automático del kernel va a `/cores`, que es de root y suele
estar con el límite en cero: `ulimit -c unlimited` no alcanza. En vez de eso el
fixture se lanza bajo LLDB y, con el proceso ya detenido en la señal, se le pide
`process save-core`. Detalle que cuesta una tarde si no se sabe: en modo batch
LLDB **abandona la lista de `-o` en cuanto el proceso revienta**, así que el
comando va en `-k` (`--one-line-on-crash`), que es la lista que corre justo ahí.

Lo que la CI comprueba sobre ese core, y que es la base de las fases 2 y 4:

```
* thread #1, stop reason = ESR_EC_DABORT_EL0 (fault address: 0x8)
  * frame #0: segfault`leer_valor(m=0x0, indice=0) at segfault.c:35:21
    frame #1: segfault`promediar(mediciones=0x0, cantidad=3) at segfault.c:41:18
    frame #2: segfault`main at segfault.c:52:31
(lldb) frame variable
(const Medicion *) m = NULL
(int) indice = 0
(int) escala = 1
```

**La señal se lee distinto según de dónde venga.** En vivo, LLDB y el reporte de
caída dicen `EXC_BAD_ACCESS (code=1, address=0x8)`; leído desde el core, el mismo
fallo es `ESR_EC_DABORT_EL0 (fault address: 0x8)`. La dirección coincide, el
nombre no. `load_core` promete devolver «la señal que causó el fallo», así que no
puede prometer un nombre que depende de si el proceso seguía vivo.

## Herramientas

| Herramienta | Parámetros | Devuelve |
|---|---|---|
| `ping` | — | `ok`, versión y ruta del LLDB que usarán las demás |
| `load_target` | `binary` | arquitectura, plataforma, número de módulos cargados, si hay símbolos de depuración, y los avisos de LLDB tal cual |
| `load_core` | `binary`, `core` | si el core cargó, arquitectura, cuántos hilos, cuál falló y dónde estaba parado |
| `list_threads` | `binary`, `core?` | hilos con `tid`, posición y razón de parada |
| `backtrace` | `binary`, `core?`, `limit?` | frames con índice, módulo, símbolo, archivo y línea; `selected` marca dónde está parado |
| `frame_variables` | `binary`, `core?`, `frame?` | variables y argumentos de ese frame, con tipo, y de qué función son |
| `read_memory` | `binary`, `core?`, `address`, `length?` | los bytes en hexadecimal y como texto |
| `disassemble` | `binary`, `core?`, `symbol?`/`address?`, `count?` | instrucciones con dirección, desplazamiento, mnemónico y operandos; `current` marca el PC |

Todas reciben el target en sus parámetros: no hay una sesión abierta que mantener
entre llamadas. `core` es opcional en todas menos en `load_core`, que existe
precisamente para confirmar que el binario y el coredump casan antes de creerse lo
que digan las demás.

El plan llamaba `lldb_version` a una herramienta de la fase 1; no existe como tal,
porque `ping` ya devuelve exactamente eso y una segunda herramienta con el mismo
contenido solo gasta contexto del modelo en el listado.

`has_debug_info` sale de que LLDB **no** haya avisado `no debug symbols` al abrir el
target: es su propio juicio, no una deducción nuestra. Los avisos se devuelven
literales, sin reinterpretar, por la misma razón.

Todas se anotan como `readOnlyHint: true` y devuelven JSON estructurado
(`structuredContent`), no el texto crudo de LLDB.

## La salida va acotada

**Ninguna respuesta pasa de 8 KB.** Un `disassemble` sin tope devuelve decenas de
miles de caracteres, y lo que entra en el contexto del modelo ya no se puede sacar.
El recorte se hace en tres sitios, y cada uno existe por un motivo distinto:

- **Por lista.** `Budget.fit` serializa el resultado, y si no cabe busca por bisección
  cuántos elementos sí caben. El resultado recortado lo **dice**: `truncated: true`,
  `shown: N` y `total: M` —o `total: null` cuando ni siquiera se sabe cuántos había,
  porque la lista ya venía cortada de LLDB. Una lista corta que se presenta como
  completa es peor que ninguna.
- **Por campo.** El volcado de un `struct` grande cabe entero en una sola variable, así
  que cada valor se recorta a 1 KB *antes* de medir el conjunto: si no, una variable se
  comería el presupuesto y dejaría fuera a las demás.
- **Por avisos.** Un binario con cientos de módulos sin símbolos da un aviso por módulo.
  Se devuelven los 20 primeros, recortados a 256 caracteres, y una última línea que dice
  cuántos quedaron fuera.

Un detalle que conviene saber: el SDK, siguiendo el protocolo, **repite el mismo JSON
como texto** en `content` para clientes que no leen `structuredContent`. Así que una
llamada cuesta aproximadamente el doble del tope. La duplicación es del protocolo, no
de este servidor, pero se paga igual.

## Decisiones de diseño

**`--batch` contra sesión persistente.** La fase 1 arranca invocando
`lldb --batch -o "<cmd>"`, una invocación por llamada: funciona siempre, es
trivialmente reproducible y no se corrompe entre llamadas. Una sesión persistente es
más rápida y mantiene estado, pero hay que vigilarle el ciclo de vida. Consecuencia
que afecta a la firma de las herramientas de la fase 2: **sin estado entre llamadas,
`load_core` no deja un target cargado** para que `backtrace` lo use después, así que
o cada herramienta recibe `binary` y `core` en sus parámetros, o la sesión pasa a ser
persistente. **Resuelto: sin estado, el target va en cada llamada**, materializado en
`LLDBTarget` (binario obligatorio, core opcional), que además valida que las rutas
existan, no sean directorios y se puedan leer *antes* de lanzar LLDB —así un binario
inexistente da un error legible y no el crudo del depurador.

**Lo que viene del modelo no entra crudo en un comando.** Los comandos de LLDB se
arman concatenando texto (`disassemble --name <símbolo>`), así que un símbolo con un
salto de línea o un `--flag` dentro no sería un símbolo: sería otro comando. `symbol`
pasa por una lista blanca de caracteres; `address` se parsea a entero y se **reimprime**,
de modo que lo que llega a LLDB lo escribió este código, no el modelo; los registros se
aceptan solo por nombre (`$sp`); y los enteros van acotados. Un servidor que promete no
dar una shell y arma comandos por concatenación sin filtrar no está prometiendo nada.

**Errores.** Un LLDB que falla devuelve un error MCP legible —qué comando, qué
código de salida, qué dijo `stderr`— y nunca una cadena vacía. `LLDBError` cubre ocho
modos: ejecutable ausente, fallo al lanzar, tiempo agotado, muerte por señal, código
de salida distinto de cero, y las tres validaciones del target (no existe, no es un
archivo, no se puede leer).

**Sobre un core, LLDB sale con código distinto de cero aunque todo haya ido bien.**
Por eso las herramientas capturan la salida en vez de exigir código 0, y el juicio de
si algo falló se hace leyendo la transcripción, no el código de salida.

**La salida se parte por el eco de cada comando.** LLDB imprime `(lldb) <comando>`
antes de la salida de cada uno, así que una invocación con varios `-o` se puede
dividir de forma fiable (`LLDBTranscript`). Con dos matices que costaron una tarde,
los dos porque las primeras muestras se tomaron con `2>&1` y recortando la primera
línea: **LLDB hace eco también de un comando que nadie pidió** —el `target create
"..." --core "..."` con el que se abre a sí mismo—, y la carga del core es la salida
de *ese* eco, no un preámbulo suelto; y **parte de los avisos salen por `stderr`**. Por
eso el preámbulo se extiende hasta el primer comando que sí se pidió, y se arma con
`stderr` por delante. Mientras eso no estuvo bien, `load_core` decía `loaded: false`
con el coredump perfectamente cargado.

**Las tuberías se drenan mientras el proceso vive.** Esperar a que LLDB termine y
leer después bloquea al depurador en cuanto su salida pasa del buffer de la tubería,
que es exactamente lo que hará `disassemble`.
