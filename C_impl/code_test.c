/*
 * Project: SME-P2
 *
 * Authors : Renzo Rubiño and Gustavo Sutter
 * Universidad Autónoma de Madrid
 * This work has been partially supported by the Madrid Regional Government 
 * (Comunidad de Madrid) through the Industrial Doctorates grant program 
 * (Ref. IND2025/TIC-36481).
 *
 * Last review: 2026-12-13, by Renzo Rubiño.
 *
 * Copyright (C) 2026 Renzo Rubiño and Gustavo Sutter
 * SPDX-License-Identifier: GPL-3.0-or-later
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program. If not, see <https://www.gnu.org/licenses/>.
 */

/*
 * code_test.c -- Modelo en software de los estimadores de mediana.
 *
 * Lee el estimulo una vez y alimenta todos los metodos muestra a muestra. En
 * cada punto del calendario imprime "MED <TAG> <N> <valor>", con N = muestras
 * procesadas sin contar las 5 iniciales:
 *     N = PASO_FINO, 2*PASO_FINO, ..., LIMITE_FINO, LIMITE_FINO + PASO, ..., n_max
 * (LIMITE_FINO = 0: paso uniforme). Como en el HW, la muestra f va al
 * conjunto f % NUM_CONJUNTOS.
 *
 * TAG (se habilitan con -DEN_<TAG>; EXACTA siempre se calcula):
 *   P2_PROM  promedio de las medianas P^2 de cada conjunto
 *   P2_GLOB  P^2 sobre todo el flujo
 *   BUCK<n>  histograma de n buckets, uno por tamaño de LISTA_BUCKS
 *   EXACTA   referencia: histograma de 2^DATA_BITS casillas, o dos
 *            monticulos si DATA_BITS > HIST_MAX_BITS
 *
 * Uso: ./code_test <estimulo> [paso] [n_max] [paso_fino] [limite_fino]
 */

#include <stdio.h>
#include <stdint.h>
#include <string.h>
#include <stdlib.h>
#include "../p2_lib/p_square.h"
#include "../median_lib/median.h"

#ifndef NUM_CONJUNTOS
#define NUM_CONJUNTOS    9          /* = NUM_CONJ de p2_fsm_top.v */
#endif

#ifndef LISTA_BUCKS
#define LISTA_BUCKS      256, 512   /* = 2^BITS_A, 2^BITS_B de tb_median_buck_windowed.v */
#endif

#ifndef PASO_MUESTRAS
#define PASO_MUESTRAS    1024
#endif

#ifndef PASO_FINO
#define PASO_FINO        64
#endif

#ifndef LIMITE_FINO
#define LIMITE_FINO      1024
#endif

#ifndef MUESTRAS_MAX
#define MUESTRAS_MAX     131072
#endif

#ifndef DATA_BITS
#define DATA_BITS        16
#endif
#if DATA_BITS < 1 || DATA_BITS > 32
#error "DATA_BITS debe estar entre 1 y 32"
#endif
#define NUM_VALORES      ((uint64_t)1 << DATA_BITS)

#ifndef HIST_MAX_BITS
#define HIST_MAX_BITS    20
#endif
#if DATA_BITS <= HIST_MAX_BITS
#define EXACTA_POR_HIST
#endif

/* Metodos al compilar a mano. test_vivado_new.py pasa -DEN_DESDE_CMDLINE y
 * sus propios -DEN_<TAG>. */
#ifndef EN_DESDE_CMDLINE
#define EN_P2_PROM
#define EN_P2_GLOB
#define EN_BUCK
#endif

#define IDX_P2_PROM      0
#define IDX_P2_GLOB      1
#define IDX_EXACTA       2
#define NUM_METODOS      3

static const char *const TAG_METODO[NUM_METODOS] = {
    [IDX_P2_PROM] = "P2_PROM",
    [IDX_P2_GLOB] = "P2_GLOB",
    [IDX_EXACTA]  = "EXACTA",
};

/* Formato compartido con RE_MEDIANA de test_vivado_new.py */
#define FMT_MEDIANA      "MED %s %u %.4f\n"
#define FMT_MED_BUCK     "MED BUCK%u %u %.4f\n"

#define BUCK_MIN         0.0
#define BUCK_MAX         ((double)(NUM_VALORES - 1))


/* Lee un archivo con un valor hexadecimal por elemento */
uint32_t *load_hex_file(const char *filename, uint32_t *num_values, char separator)
{
    FILE *fp = fopen(filename, "r");
    if (!fp)
    {
        return NULL;
    }
    uint32_t capacity = 1024;
    uint32_t count = 0;
    uint32_t *array = malloc(capacity * sizeof(uint32_t));
    if (!array)
    {
        fclose(fp);
        return NULL;
    }
    char buffer[64];
    uint32_t index = 0;
    int c;

    while ((c = fgetc(fp)) != EOF){
        if (c == separator){
            buffer[index] = '\0';
            if (strlen(buffer) > 0){
                if (count >= capacity){
                    capacity *= 2;
                    uint32_t *tmp = realloc(array, capacity * sizeof(uint32_t));
                    if (!tmp){
                        free(array);
                        fclose(fp);
                        return NULL;
                    }
                    array = tmp;
                }
                array[count++] = (uint32_t)strtoul(buffer, NULL, 16);
            }
            index = 0;
        }else{
            if (index < (uint32_t)(sizeof(buffer) - 1)){
                buffer[index++] = (char)c;
            }
        }
    }

    if (index > 0){
        buffer[index] = '\0';
        if (count >= capacity){
            capacity++;
            uint32_t *tmp = realloc(array, capacity * sizeof(uint32_t));
            if (!tmp){
                free(array);
                fclose(fp);
                return NULL;
            }
            array = tmp;
        }
        array[count++] = (uint32_t)strtoul(buffer, NULL, 16);
    }
    fclose(fp);
    *num_values = count;
    return array;
}


/* Estado de los metodos (static: los histogramas no entran en la pila) */
#ifdef EN_P2_PROM
static double   q_conj[NUM_CONJUNTOS][NUM_MARCADORES];
static uint32_t n_conj[NUM_CONJUNTOS][NUM_MARCADORES];
static double   np_conj[NUM_CONJUNTOS][NUM_MARCADORES];
#endif
#ifdef EN_P2_GLOB
static double   q_glob[NUM_MARCADORES];
static uint32_t n_glob[NUM_MARCADORES];
static double   np_glob[NUM_MARCADORES];
#endif
#ifdef EN_BUCK
static const uint32_t lista_bucks[] = { LISTA_BUCKS };
#define NUM_TAM_BUCKS    (sizeof(lista_bucks) / sizeof(lista_bucks[0]))
static uint32_t *hist_buck[NUM_TAM_BUCKS];

static void buckets_sumar(double v)
{
    uint32_t b;
    for (b = 0; b < NUM_TAM_BUCKS; b++) {
        hist_buck[b][buckets_indice(v, BUCK_MIN, BUCK_MAX, lista_bucks[b])]++;
    }
}
#endif

#ifdef EXACTA_POR_HIST
static uint32_t hist_exacta[NUM_VALORES];
#else
/* Mediana movil exacta: max-heap 'bajo' con la mitad inferior y min-heap
 * 'alto' con la superior, con n_bajo == n_alto o n_bajo == n_alto + 1. */
static uint32_t *heap_bajo, *heap_alto;
static uint32_t  n_bajo, n_alto;

static void heap_push(uint32_t *h, uint32_t *n, uint32_t v, int es_max)
{
    uint32_t i = (*n)++;
    while (i > 0) {
        uint32_t p = (i - 1) / 2;
        if (es_max ? (h[p] >= v) : (h[p] <= v)) break;
        h[i] = h[p];
        i = p;
    }
    h[i] = v;
}

static uint32_t heap_pop(uint32_t *h, uint32_t *n, int es_max)
{
    uint32_t top = h[0];
    uint32_t v   = h[--(*n)];
    uint32_t i   = 0;
    for (;;) {
        uint32_t c = 2 * i + 1;
        if (c >= *n) break;
        if (c + 1 < *n && (es_max ? (h[c + 1] > h[c]) : (h[c + 1] < h[c]))) c++;
        if (es_max ? (v >= h[c]) : (v <= h[c])) break;
        h[i] = h[c];
        i = c;
    }
    h[i] = v;
    return top;
}

/* Misma definicion que mediana_histograma() */
static double mediana_vistas(void)
{
    if (n_bajo == 0)
        return 0.0;
    if (n_bajo > n_alto)
        return (double)heap_bajo[0];
    return ((double)heap_bajo[0] + (double)heap_alto[0]) / 2.0;
}
#endif

static void exacta_sumar(uint32_t v)
{
#ifdef EXACTA_POR_HIST
    hist_exacta[v]++;
#else
    if (n_bajo == 0 || v <= heap_bajo[0])
        heap_push(heap_bajo, &n_bajo, v, 1);
    else
        heap_push(heap_alto, &n_alto, v, 0);
    if (n_bajo > n_alto + 1)
        heap_push(heap_alto, &n_alto, heap_pop(heap_bajo, &n_bajo, 1), 0);
    else if (n_alto > n_bajo)
        heap_push(heap_bajo, &n_bajo, heap_pop(heap_alto, &n_alto, 0), 1);
#endif
}

/* 1 si N = n pertenece al calendario */
static int es_punto(uint32_t n, uint32_t paso, uint32_t paso_fino, uint32_t limite_fino)
{
    if (n <= limite_fino)
        return (n % paso_fino) == 0;
    return ((n - limite_fino) % paso) == 0;
}

/* Imprime las medianas con n_proc muestras procesadas (mas las 5 iniciales) */
static void emitir_checkpoint(uint32_t n_proc)
{
    double   medians[NUM_METODOS]   = {0};
    uint8_t  calculado[NUM_METODOS] = {0};
    uint32_t k;

#ifdef EN_P2_PROM
    {
        double   suma = 0.0;
        uint32_t c;
        for (c = 0; c < NUM_CONJUNTOS; c++) {
            suma += q_conj[c][2];
        }
        medians[IDX_P2_PROM]   = suma / NUM_CONJUNTOS;
        calculado[IDX_P2_PROM] = 1;
    }
#endif

#ifdef EN_P2_GLOB
    medians[IDX_P2_GLOB]   = q_glob[2];
    calculado[IDX_P2_GLOB] = 1;
#endif

#ifdef EXACTA_POR_HIST
    medians[IDX_EXACTA]   = mediana_histograma(hist_exacta, (uint32_t)NUM_VALORES, n_proc + NUM_MARCADORES);
#else
    medians[IDX_EXACTA]   = mediana_vistas();
#endif
    calculado[IDX_EXACTA] = 1;

    for (k = 0; k < NUM_METODOS; k++) {
        if (calculado[k]) printf(FMT_MEDIANA, TAG_METODO[k], n_proc, medians[k]);
    }
#ifdef EN_BUCK
    for (k = 0; k < NUM_TAM_BUCKS; k++) {
        printf(FMT_MED_BUCK, lista_bucks[k], n_proc,
               buckets_median_hist(hist_buck[k], lista_bucks[k], n_proc + NUM_MARCADORES,
                                   BUCK_MIN, BUCK_MAX));
    }
#endif
}


int main(int argc, char **argv)
{
    if (argc < 2) {
        fprintf(stderr, "Uso: %s <estimulo> [paso] [n_max] [paso_fino] [limite_fino]\n", argv[0]);
        return EXIT_FAILURE;
    }

    const char *archivo  = argv[1];
    uint32_t    paso     = (argc > 2) ? (uint32_t)strtoul(argv[2], NULL, 10) : PASO_MUESTRAS;
    uint32_t    n_max    = (argc > 3) ? (uint32_t)strtoul(argv[3], NULL, 10) : MUESTRAS_MAX;
    uint32_t    p_fino   = (argc > 4) ? (uint32_t)strtoul(argv[4], NULL, 10) : PASO_FINO;
    uint32_t    lim_fino = (argc > 5) ? (uint32_t)strtoul(argv[5], NULL, 10) : LIMITE_FINO;
    double      iniciales[NUM_MARCADORES];
    uint32_t    i, f;

    if (paso == 0 || n_max < paso || p_fino == 0 || (lim_fino % p_fino) != 0) {
        fprintf(stderr, "Error: paso (%u), n_max (%u), paso_fino (%u) o limite_fino (%u) invalidos\n",
                paso, n_max, p_fino, lim_fino);
        return EXIT_FAILURE;
    }

    /* Lectura y validacion del estimulo */
    uint32_t arch_long = 0;
    uint32_t *datos = load_hex_file(archivo, &arch_long, '\n');
    if (datos == NULL) {
        fprintf(stderr, "Error: no se pudo leer %s\n", archivo);
        return EXIT_FAILURE;
    }
    if (arch_long < NUM_MARCADORES + n_max) {
        fprintf(stderr, "Error: %s tiene %u muestras (< %u)\n", archivo, arch_long, NUM_MARCADORES + n_max);
        free(datos);
        return EXIT_FAILURE;
    }
    for (i = 0; i < NUM_MARCADORES + n_max; i++) {
        if (datos[i] >= NUM_VALORES) {
            fprintf(stderr, "Error: la muestra %u (0x%X) no entra en DATA_BITS = %u bits\n",
                    i, datos[i], (uint32_t)DATA_BITS);
            free(datos);
            return EXIT_FAILURE;
        }
    }

#ifdef EN_BUCK
    for (i = 0; i < NUM_TAM_BUCKS; i++) {
        uint32_t nb = lista_bucks[i];
        if (nb == 0 || nb > NUM_VALORES || (nb & (nb - 1)) != 0) {
            fprintf(stderr, "Error: %u buckets no es una potencia de 2 entre 1 y %llu\n", nb,
                    (unsigned long long)NUM_VALORES);
            free(datos);
            return EXIT_FAILURE;
        }
        hist_buck[i] = calloc(nb, sizeof(uint32_t));
        if (hist_buck[i] == NULL) {
            fprintf(stderr, "Error: sin memoria para el histograma de %u buckets\n", nb);
            free(datos);
            return EXIT_FAILURE;
        }
    }
#endif

#ifndef EXACTA_POR_HIST
    heap_bajo = malloc((size_t)(NUM_MARCADORES + n_max) * sizeof(uint32_t));
    heap_alto = malloc((size_t)(NUM_MARCADORES + n_max) * sizeof(uint32_t));
    if (heap_bajo == NULL || heap_alto == NULL) {
        fprintf(stderr, "Error: sin memoria para guardar %u muestras\n", NUM_MARCADORES + n_max);
        free(datos);
        return EXIT_FAILURE;
    }
    n_bajo = n_alto = 0;
#endif

    /* Las 5 muestras iniciales */
    for (i = 0; i < NUM_MARCADORES; i++) {
        iniciales[i] = (double)datos[i];
        exacta_sumar(datos[i]);
#ifdef EN_BUCK
        buckets_sumar(iniciales[i]);
#endif
    }

#ifdef EN_P2_PROM
    for (i = 0; i < NUM_CONJUNTOS; i++) {
        double init_copy[NUM_MARCADORES];
        memcpy(init_copy, iniciales, sizeof(init_copy));
        inicializar_marcadores(init_copy, q_conj[i], n_conj[i], np_conj[i]);
    }
#endif
#ifdef EN_P2_GLOB
    {
        double init_copy[NUM_MARCADORES];
        memcpy(init_copy, iniciales, sizeof(init_copy));
        inicializar_marcadores(init_copy, q_glob, n_glob, np_glob);
    }
#endif

    /* Flujo: una muestra por vez */
    for (f = 0; f < n_max; f++) {
        uint32_t v = datos[NUM_MARCADORES + f];
        double   x = (double)v;
        (void)x;

#ifdef EN_P2_PROM
        {
            uint32_t c = f % NUM_CONJUNTOS;
            p2_actualizar(x, q_conj[c], n_conj[c], np_conj[c]);
        }
#endif
#ifdef EN_P2_GLOB
        p2_actualizar(x, q_glob, n_glob, np_glob);
#endif
#ifdef EN_BUCK
        buckets_sumar(x);
#endif
        exacta_sumar(v);

        if (es_punto(f + 1, paso, p_fino, lim_fino)) {
            emitir_checkpoint(f + 1);
        }
    }

#ifdef EN_BUCK
    for (i = 0; i < NUM_TAM_BUCKS; i++) {
        free(hist_buck[i]);
    }
#endif
#ifndef EXACTA_POR_HIST
    free(heap_bajo);
    free(heap_alto);
#endif
    free(datos);
    return 0;
}
