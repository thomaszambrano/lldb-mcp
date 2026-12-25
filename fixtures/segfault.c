// Un fallo con una causa inequivoca, para tener verdad de terreno contra la que
// comparar lo que el modelo diagnostique.
//
// Verdad de terreno:
//   - La senal es SIGSEGV (EXC_BAD_ACCESS) al leer la direccion 0x8, no 0x0:
//     `valor` esta ocho bytes dentro de struct Medicion, asi que la
//     desreferencia nula cae en el desplazamiento del campo.
//   - El frame culpable es `leer_valor`, en la linea marcada mas abajo con
//     "revienta aqui". La CI deriva el numero de esa marca, no de este
//     comentario, que se desfasa en cuanto alguien escribe una linea arriba.
//   - La pila tiene tres frames propios, en las lineas donde esta la llamada:
//     leer_valor (37) <- promediar (43) <- main (54).
//   - La causa real esta un frame mas arriba de donde revienta: `mediciones`
//     se declara nulo en main y nunca se asigna. `leer_valor` solo es la
//     victima, y distinguir las dos cosas es lo que se le pide al modelo.
//
// Comprobado contra el reporte de caida de macOS: EXC_BAD_ACCESS / SIGSEGV,
// KERN_INVALID_ADDRESS at 0x0000000000000008.
//
// Ojo con la senal, que `load_core` va a tener que devolver: en vivo LLDB y el
// reporte de caida dicen EXC_BAD_ACCESS (code=1, address=0x8), pero leido desde
// el core el mismo fallo aparece como ESR_EC_DABORT_EL0 (fault address: 0x8).
// Es la misma direccion contada de otra manera; la herramienta no debe prometer
// un nombre de senal que depende de si el proceso seguia vivo.

#include <stdio.h>
#include <string.h>

struct Medicion {
    int id;
    double valor;
    char etiqueta[16];
};

static int leer_valor(const struct Medicion *m, int indice) {
    int escala = indice * 2 + 1;
    return (int)(m->valor * escala);  // <-- revienta aqui: m es NULL
}

static int promediar(const struct Medicion *mediciones, int cantidad) {
    int total = 0;
    for (int i = 0; i < cantidad; i++) {
        total += leer_valor(&mediciones[i], i);
    }
    return cantidad > 0 ? total / cantidad : 0;
}

int main(void) {
    struct Medicion patron = {.id = 7, .valor = 3.5};
    strncpy(patron.etiqueta, "calibracion", sizeof(patron.etiqueta) - 1);
    printf("patron %d (%s) = %.2f\n", patron.id, patron.etiqueta, patron.valor);

    const struct Medicion *mediciones = NULL;  // el bug: nunca se asigna
    printf("promedio = %d\n", promediar(mediciones, 3));
    return 0;
}
