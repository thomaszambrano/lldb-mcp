# Fase 4: diagnosticar un fallo con ocho llamadas acotadas

La pregunta que cierra el proyecto no es si el servidor arranca, sino si lo que
expone basta para diagnosticar un fallo **sin `expression`, sin `call` y sin
`process launch`**. Este documento la responde con una sesión real.

Todo lo que se cita aquí sale de [`transcripcion.md`](transcripcion.md), que es
el artefacto que generó `scripts/transcript.py` en la ejecución de CI
`51819412694` contra `fixtures/segfault` y su coredump, con
`lldb-2100.0.17.203` sobre macOS arm64. Ningún bloque está escrito a mano.

## La verdad de terreno

El fixture tiene una causa inequívoca, escrita en el fuente antes de mirar
ninguna salida:

- `main` declara `const struct Medicion *mediciones = NULL` y nunca lo asigna
  (`segfault.c:53`).
- `promediar` toma `&mediciones[i]`, que sobre un puntero nulo sigue siendo
  nulo.
- `leer_valor` hace `m->valor`, y `valor` está ocho bytes dentro del struct, así
  que la dirección que falla es `0x8` y no `0x0`.

Un diagnóstico correcto tiene que separar dos cosas: **dónde revienta**
(`leer_valor`) y **quién lo causa** (`main`). Confundirlas es el error natural,
porque el frame 0 es el que salta a la vista.

## Las ocho llamadas

| # | Llamada | Lo que aporta |
|---|---------|---------------|
| 1 | `load_core` | El core corresponde al binario, y el fallo tiene nombre y sitio |
| 2 | `list_threads` | Un solo hilo: no hay otro sospechoso |
| 3 | `backtrace limit=10` | La cadena de llamadas completa, cuatro frames |
| 4–6 | `frame_variables` de los frames 0, 1 y 2 | El puntero es nulo en los tres: la causa está arriba |
| 7 | `disassemble leer_valor count=12` | El acceso exacto que mata el proceso |
| 8 | `read_memory $sp 32` | El marco no está pisado: el fallo no es corrupción de pila |

Las tres primeras son orientación; las tres del medio son el diagnóstico; las
dos últimas descartan la hipótesis alternativa.

## Qué se ve en cada paso

**`load_core` ya da el titular.** No hace falta pedir la pila para saber dónde
estamos:

```json
{
  "arch": "arm64",
  "crashed_thread": 1,
  "file": "segfault.c",
  "line": 37,
  "loaded": true,
  "stop_reason": "ESR_EC_DABORT_EL0 (fault address: 0x8)",
  "symbol": "leer_valor(m=0x0000000000000000, indice=0)",
  "threads": 1
}
```

Tres cosas de aquí valen más que el resto de la sesión:

1. `fault address: 0x8`, no `0x0`. Una desreferencia nula sobre un campo que no
   es el primero. Esto solo ya acota la búsqueda a un acceso `->` sobre algo que
   no es el primer miembro.
2. El símbolo viene con los argumentos puestos: `m=0x0000000000000000`. LLDB los
   imprime en la propia línea del frame, así que el servidor no tiene que pedir
   nada más para que el valor culpable esté a la vista en la primera respuesta.
3. `ESR_EC_DABORT_EL0` y no `EXC_BAD_ACCESS`. Leído desde un core, el mismo
   fallo tiene otro nombre que en vivo. La herramienta devuelve lo que LLDB
   dice en lugar de prometer un nombre de señal que depende de si el proceso
   seguía respirando.

**La pila da la cadena, no la causa.** Cuatro frames, tres propios:

```
0  leer_valor(m=0x0000000000000000, indice=0)   segfault.c:37
1  promediar(mediciones=0x0000000000000000, cantidad=3)  segfault.c:43
2  main                                          segfault.c:54
3  start + 6992                                  dyld
```

Aquí es donde se decide el diagnóstico. El nulo no aparece en el frame 0: ya
venía en el frame 1, y en el 1 tampoco nació. `frame_variables` del frame 2 lo
remata:

```json
{
  "name": "mediciones",
  "type": "const Medicion *",
  "value": "NULL"
}
```

En el mismo frame, `patron` está perfectamente formado —`id = 7`,
`valor = 3.5`, `etiqueta = "calibracion"`—, lo que descarta que el struct esté
roto. El bug es que `mediciones` nunca apuntó a `patron`.

**El desensamblado confirma el acceso.** La instrucción marcada `current` es la
que importa:

```json
{ "address": "0x100000658", "current": true, "mnemonic": "ldr", "operands": "d0, [x8, #0x8]" }
```

`[x8, #0x8]` con `x8` cargado del argumento: el `+8` del desplazamiento de
`valor` dentro del struct, el mismo `0x8` del `stop_reason`. Las dos mitades del
diagnóstico cierran por sitios distintos.

**La lectura de pila descarta lo otro.** Treinta y dos bytes bajo `$sp` con
valores plausibles y una dirección de retorno a `dyld`: el marco no está pisado.
Si el fallo hubiera sido corrupción de pila, aquí se vería.

## Lo que esto demuestra

El diagnóstico sale entero de **ocho llamadas de solo lectura**. En ningún
momento hizo falta evaluar una expresión en el proceso: los valores que
decidieron el caso —`m=0x0`, `mediciones=NULL`, `patron` intacto— los imprime
LLDB como parte de la descripción del frame y de `frame variable`, que leen
memoria y símbolos sin ejecutar código del programa.

Las respuestas tampoco salen caras. La mayor de la sesión es el desensamblado,
con **1255 B** de contenido estructurado frente al tope de 8192 B; las demás van
entre 177 y 695 B. La sesión entera cabe de sobra en el contexto de cualquier
modelo, aun contando que el SDK manda ese mismo JSON duplicado como texto y por
tanto lo que viaja por el cable es el doble.

## Lo que todavía no hace

Tres cosas que esta transcripción deja ver y que no están resueltas:

- `read_memory` devuelve `"address": "$sp"`, el registro tal como se pidió, en
  lugar de la dirección que resolvió. Para leer el siguiente bloque hay que
  pedir otro desplazamiento relativo en vez de sumar sobre lo devuelto.
- `frame_variables` devuelve el struct como el texto que imprime LLDB
  (`"{\n  (int) id = 7\n ...}"`), no como campos. Para structs grandes eso gasta
  presupuesto en llaves y saltos de línea.
- No hay forma de pedir el fuente alrededor de una línea. El modelo sabe que el
  fallo está en `segfault.c:37` pero tiene que abrir el archivo por su cuenta.

Ninguna de las tres estorbó aquí. Las tres son trabajo de una fase 5 si la hay.
