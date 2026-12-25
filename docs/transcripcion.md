<!-- Generado por scripts/transcript.py en la ejecucion de CI 51819412694
     (commit f8812cd, macOS arm64, lldb-2100.0.17.203). No se edita a mano:
     para refrescarlo, baja el artefacto `diagnostico` de una ejecucion verde.
     `gh run download <id> -n diagnostico -D docs` -->

# Diagnostico de un coredump a traves de lldb-mcp

Generado por `scripts/transcript.py`. Cada bloque es una llamada real al
servidor por stdio y la respuesta que devolvio; nada esta escrito a mano.

- Servidor: `lldb-mcp 0.1.0`
- Binario: `fixtures/segfault`
- Core: `fixtures/segfault.core`
- Llamadas: 8

## El fallo

El core carga sobre `arm64` y para por `ESR_EC_DABORT_EL0 (fault address: 0x8)`. El hilo culpable es el 1, dentro de `leer_valor(m=0x0000000000000000, indice=0)` en `segfault.c:37`.

## La secuencia

### 1. Abrir el coredump

Lo primero es saber si el core corresponde al binario y por que paro.

```json
{
  "arguments": {
    "binary": "fixtures/segfault",
    "core": "fixtures/segfault.core"
  },
  "name": "load_core"
}
```

Respuesta (349 B):

```json
{
  "arch": "arm64",
  "binary": "/Users/runner/work/lldb-mcp/lldb-mcp/fixtures/segfault",
  "core": "/Users/runner/work/lldb-mcp/lldb-mcp/fixtures/segfault.core",
  "crashed_thread": 1,
  "file": "segfault.c",
  "line": 37,
  "loaded": true,
  "stop_reason": "ESR_EC_DABORT_EL0 (fault address: 0x8)",
  "symbol": "leer_valor(m=0x0000000000000000, indice=0)",
  "threads": 1,
  "warnings": []
}
```

### 2. Ver los hilos

Hay que descartar que el fallo venga de un hilo distinto del que paro.

```json
{
  "arguments": {
    "binary": "fixtures/segfault",
    "core": "fixtures/segfault.core"
  },
  "name": "list_threads"
}
```

Respuesta (279 B):

```json
{
  "shown": 1,
  "threads": [
    {
      "file": "segfault.c",
      "index": 1,
      "line": 37,
      "module": "segfault",
      "pc": "0x0000000100000658",
      "selected": true,
      "stop_reason": "ESR_EC_DABORT_EL0 (fault address: 0x8)",
      "symbol": "leer_valor(m=0x0000000000000000, indice=0)",
      "tid": "0x4014"
    }
  ],
  "total": 1,
  "truncated": false
}
```

### 3. Pedir la pila

La pila dice quien llamo a quien hasta la instruccion que revienta.

```json
{
  "arguments": {
    "binary": "fixtures/segfault",
    "core": "fixtures/segfault.core",
    "limit": 10
  },
  "name": "backtrace"
}
```

Respuesta (695 B):

```json
{
  "frames": [
    {
      "column": 21,
      "file": "segfault.c",
      "index": 0,
      "line": 37,
      "module": "segfault",
      "pc": "0x0000000100000658",
      "selected": true,
      "symbol": "leer_valor(m=0x0000000000000000, indice=0)"
    },
    {
      "column": 18,
      "file": "segfault.c",
      "index": 1,
      "line": 43,
      "module": "segfault",
      "pc": "0x00000001000005d8",
      "selected": false,
      "symbol": "promediar(mediciones=0x0000000000000000, cantidad=3)"
    },
    {
      "column": 31,
      "file": "segfault.c",
      "index": 2,
      "line": 54,
      "module": "segfault",
      "pc": "0x0000000100000548",
      "selected": false,
      "symbol": "main"
    },
    {
      "index": 3,
      "module": "dyld",
      "pc": "0x00000001839cd4e4",
      "selected": false,
      "symbol": "start + 6992"
    }
  ],
  "shown": 4,
  "stop_reason": "ESR_EC_DABORT_EL0 (fault address: 0x8)",
  "thread": 1,
  "total": 4,
  "truncated": false
}
```

### 4. Variables del frame 0 (leer_valor(m=0x0000000000000000, indice=0))

El valor de los argumentos y locales es lo que decide si el puntero venia mal de origen o se estropeo aqui.

```json
{
  "arguments": {
    "binary": "fixtures/segfault",
    "core": "fixtures/segfault.core",
    "frame": 0
  },
  "name": "frame_variables"
}
```

Respuesta (287 B):

```json
{
  "file": "segfault.c",
  "frame": 0,
  "line": 37,
  "shown": 3,
  "symbol": "leer_valor(m=0x0000000000000000, indice=0)",
  "total": 3,
  "truncated": false,
  "variables": [
    {
      "name": "m",
      "type": "const Medicion *",
      "value": "NULL"
    },
    {
      "name": "indice",
      "type": "int",
      "value": "0"
    },
    {
      "name": "escala",
      "type": "int",
      "value": "1"
    }
  ]
}
```

### 5. Variables del frame 1 (promediar(mediciones=0x0000000000000000, cantidad=3))

El valor de los argumentos y locales es lo que decide si el puntero venia mal de origen o se estropeo aqui.

```json
{
  "arguments": {
    "binary": "fixtures/segfault",
    "core": "fixtures/segfault.core",
    "frame": 1
  },
  "name": "frame_variables"
}
```

Respuesta (345 B):

```json
{
  "file": "segfault.c",
  "frame": 1,
  "line": 43,
  "shown": 4,
  "symbol": "promediar(mediciones=0x0000000000000000, cantidad=3)",
  "total": 4,
  "truncated": false,
  "variables": [
    {
      "name": "mediciones",
      "type": "const Medicion *",
      "value": "NULL"
    },
    {
      "name": "cantidad",
      "type": "int",
      "value": "3"
    },
    {
      "name": "total",
      "type": "int",
      "value": "0"
    },
    {
      "name": "i",
      "type": "int",
      "value": "0"
    }
  ]
}
```

### 6. Variables del frame 2 (main)

El valor de los argumentos y locales es lo que decide si el puntero venia mal de origen o se estropeo aqui.

```json
{
  "arguments": {
    "binary": "fixtures/segfault",
    "core": "fixtures/segfault.core",
    "frame": 2
  },
  "name": "frame_variables"
}
```

Respuesta (304 B):

```json
{
  "file": "segfault.c",
  "frame": 2,
  "line": 54,
  "shown": 2,
  "symbol": "main",
  "total": 2,
  "truncated": false,
  "variables": [
    {
      "name": "patron",
      "type": "Medicion",
      "value": "{\n  (int) id = 7\n  (double) valor = 3.5\n  (char[16]) etiqueta = \"calibracion\"\n}"
    },
    {
      "name": "mediciones",
      "type": "const Medicion *",
      "value": "NULL"
    }
  ]
}
```

### 7. Desensamblar la funcion que para

Con las variables a la vista, el desensamblado confirma en que acceso exacto muere.

```json
{
  "arguments": {
    "binary": "fixtures/segfault",
    "core": "fixtures/segfault.core",
    "count": 12,
    "symbol": "leer_valor"
  },
  "name": "disassemble"
}
```

Respuesta (1255 B):

```json
{
  "function": "segfault`leer_valor:",
  "instructions": [
    {
      "address": "0x100000638",
      "current": false,
      "mnemonic": "sub",
      "offset": 0,
      "operands": "sp, sp, #0x10"
    },
    {
      "address": "0x10000063c",
      "current": false,
      "mnemonic": "str",
      "offset": 4,
      "operands": "x0, [sp, #0x8]"
    },
    {
      "address": "0x100000640",
      "current": false,
      "mnemonic": "str",
      "offset": 8,
      "operands": "w1, [sp, #0x4]"
    },
    {
      "address": "0x100000644",
      "current": false,
      "mnemonic": "ldr",
      "offset": 12,
      "operands": "w8, [sp, #0x4]"
    },
    {
      "address": "0x100000648",
      "current": false,
      "mnemonic": "lsl",
      "offset": 16,
      "operands": "w8, w8, #1"
    },
    {
      "address": "0x10000064c",
      "current": false,
      "mnemonic": "add",
      "offset": 20,
      "operands": "w8, w8, #0x1"
    },
    {
      "address": "0x100000650",
      "current": false,
      "mnemonic": "str",
      "offset": 24,
      "operands": "w8, [sp]"
    },
    {
      "address": "0x100000654",
      "current": false,
      "mnemonic": "ldr",
      "offset": 28,
      "operands": "x8, [sp, #0x8]"
    },
    {
      "address": "0x100000658",
      "current": true,
      "mnemonic": "ldr",
      "offset": 32,
      "operands": "d0, [x8, #0x8]"
    },
    {
      "address": "0x10000065c",
      "current": false,
      "mnemonic": "ldr",
      "offset": 36,
      "operands": "s2, [sp]"
    },
    {
      "address": "0x100000660",
      "current": false,
      "mnemonic": "mov.16b",
      "offset": 40,
      "operands": "v1, v2"
    },
    {
      "address": "0x100000664",
      "current": false,
      "mnemonic": "sshll.2d",
      "offset": 44,
      "operands": "v1, v1, #0x0"
    }
  ],
  "shown": 12,
  "total": 17,
  "truncated": true
}
```

### 8. Leer la pila cruda

Ultima comprobacion: los bytes bajo $sp, por si el marco esta pisado.

```json
{
  "arguments": {
    "address": "$sp",
    "binary": "fixtures/segfault",
    "core": "fixtures/segfault.core",
    "length": 32
  },
  "name": "read_memory"
}
```

Respuesta (177 B):

```json
{
  "address": "$sp",
  "ascii": "...................o.....)......",
  "bytes": 32,
  "hex": "0100000000000000000000000000000080dbdf6f01000000b429c58300000000",
  "requested": 32,
  "truncated": false
}
```

## El tope

La respuesta mas grande de la sesion es la de `disassemble`, con 1255 B de contenido estructurado, por debajo de los 8192 B que el servidor se impone. El SDK manda ese mismo JSON duplicado como texto, asi que lo que viaja por el cable es el doble.

