#!/usr/bin/env bash
# Genera el coredump del fixture sin sudo y sin tocar /cores.
#
# En macOS el volcado automatico del kernel va a /cores, que es de root y suele
# estar con el limite en cero: `ulimit -c unlimited` no alcanza, y el fixture
# tendria que correr con privilegios. En vez de eso se lanza bajo LLDB y, cuando
# el proceso queda detenido en la senal, se le pide a LLDB que escriba el core.
#
# Estilo `modified-memory`: solo las paginas sucias (pila y monton). Basta para
# backtrace, variables de un frame y lectura de memoria, y deja un archivo de
# cientos de KB en vez de cientos de MB. El texto del binario no va dentro, pero
# `load_core` recibe binario y core juntos, asi que `disassemble` igual funciona.
set -euo pipefail
cd "$(dirname "$0")"

make -s segfault
rm -f segfault.core

# -k, no -o: en modo batch LLDB abandona la lista de -o en cuanto el proceso
# revienta, y los comandos de -k son justamente los que corre entonces. Con -o,
# `process save-core` no llega a ejecutarse nunca y el core no aparece.
lldb --batch --no-lldbinit \
    -o "run" \
    -k "process save-core -s modified-memory segfault.core" \
    -k "quit" \
    -- ./segfault || true  # el proceso revienta a proposito: su codigo de salida no dice nada

if [[ ! -f segfault.core ]]; then
    echo "make-core.sh: LLDB no escribio segfault.core" >&2
    exit 1
fi

printf 'segfault.core: %s\n' "$(du -h segfault.core | cut -f1)"
