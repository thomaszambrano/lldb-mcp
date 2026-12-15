CFLAGS ?= -g -O0 -fno-omit-frame-pointer -Wall -Wextra

all: segfault

# Dos pasos, y dsymutil despues: compilando en uno solo, clang deja el .o en un
# temporal y lo borra, y LLDB se queda sin la informacion de depuracion a la que
# apunta el mapa del ejecutable ("unable to open object file").
segfault: segfault.o
	$(CC) $(CFLAGS) -o $@ $<
	dsymutil $@

segfault.o: segfault.c
	$(CC) $(CFLAGS) -c -o $@ $<

core: segfault
	./make-core.sh

clean:
	rm -rf segfault segfault.o segfault.core segfault.dSYM

.PHONY: all core clean
