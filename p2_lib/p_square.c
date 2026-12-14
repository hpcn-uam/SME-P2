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
 * p_square.c -- Implementacion del P^2 para la mediana (ver p_square.h).
 */

#include <stdint.h>
#include "p_square.h"

/* Ordena las 5 muestras iniciales (en HW: red de 9 comparadores) y carga el
 * estado de partida: q = muestras ordenadas, n = np = 1..5. */
void inicializar_marcadores(double muestras_iniciales[NUM_MARCADORES],
                            double q[NUM_MARCADORES],
                            uint32_t n[NUM_MARCADORES],
                            double np[NUM_MARCADORES])
{
    int i, j;
    double tmp;

    for (i = 1; i < NUM_MARCADORES; i++) {
        tmp = muestras_iniciales[i];
        j = i - 1;
        while (j >= 0 && muestras_iniciales[j] > tmp) {
            muestras_iniciales[j + 1] = muestras_iniciales[j];
            j--;
        }
        muestras_iniciales[j + 1] = tmp;
    }

    for (i = 0; i < NUM_MARCADORES; i++) {
        q[i]  = muestras_iniciales[i];
        n[i]  = i + 1;
        np[i] = i + 1;
    }
}

/* Un paso del P^2 con la muestra x. Los marcadores 1..3 se ajustan a partir
 * de una copia del estado (q_old, n_old), como la actualizacion en paralelo
 * del HW. Los terminos termK_C_O siguen el pipeline de p2_mark_pipeline.v:
 * K = termino, C = ciclo, O = operacion dentro del ciclo. */
void p2_actualizar(double x,
                   double q[NUM_MARCADORES],
                   uint32_t n[NUM_MARCADORES],
                   double np[NUM_MARCADORES])
{
    static const double dn[NUM_MARCADORES] = {0.0, 0.25, 0.5, 0.75, 1.0};
    int k, i, dd;
    double d, q_nuevo;
    double term1_0_0, term1_0_1, term1_0_2, term1_1_0, term1_2_0;
    double term2_0_0, term2_0_1, term2_0_2, term2_1_0, term2_2_0;
    double term3_0_0, term3_2_0;
    double termMon_0_0, termMon_0_1, termMon_1_0, termMon_2_0;
    double   q_old[NUM_MARCADORES];
    uint32_t n_old[NUM_MARCADORES];

    /* A: celda k de x; los extremos se reemplazan */
    if (x < q[0]) {
        q[0] = x;
        k = 0;
    } else if (x >= q[4]) {
        q[4] = x;
        k = 3;
    } else {
        k = 0;
        for (i = 0; i < 4; i++) {
            if (q[i] <= x && x < q[i + 1]) {
                k = i;
                break;
            }
        }
    }

    /* B: posiciones posteriores a k */
    for (i = k + 1; i < NUM_MARCADORES; i++) {
        n[i] += 1;
    }

    /* C: posiciones deseadas */
    for (i = 0; i < NUM_MARCADORES; i++) {
        np[i] += dn[i];
    }

    for (i = 0; i < NUM_MARCADORES; i++) {
        q_old[i] = q[i];
        n_old[i] = n[i];
    }

    /* D: ajuste de los marcadores internos */
    for (i = 1; i <= 3; i++) {
        d = np[i] - (double)n[i];

        if (d >= 1.0 && (n_old[i + 1] - n_old[i]) > 1) {
            dd = 1;
        } else if (d <= -1.0 && (n_old[i - 1] - n_old[i]) < -1) {
            dd = -1;
        } else {
            continue;
        }

        {
            int nim1 = n_old[i - 1], ni = n_old[i], nip1 = n_old[i + 1];
            double qim1 = q_old[i - 1], qi = q_old[i], qip1 = q_old[i + 1];

            /* Ciclo 0 */
            term1_0_0 = (double) 1.0 / (double)(nip1 - ni);
            term1_0_1 = (ni - nim1 + dd);
            term1_0_2 = (qip1 - qi);
            term2_0_0 = (double) 1.0 / (double)(ni - nim1);
            term2_0_1 = (nip1 - ni - dd);
            term2_0_2 = (qi - qim1);
            term3_0_0 = (double) 1.0 / (double)(nip1 - nim1);
            termMon_0_0 = (double) 1.0 / (double)((int)n_old[i + dd] - ni); /* en HW: reutiliza 1/denom1 o 1/denom2 */
            termMon_0_1 = (q_old[i + dd] - qi);                        /* en HW: reutiliza term1_0_2 o term2_0_2 */
            /* Ciclo 1 */
            term1_1_0 = (double) term1_0_1 * term1_0_2;
            term2_1_0 = (double) term2_0_1 * term2_0_2;
            termMon_1_0 = (double)dd * termMon_0_1;
            /* Ciclo 2 */
            term1_2_0 = (double) term1_1_0 * term1_0_0;
            term2_2_0 = (double) term2_1_0 * term2_0_0;
            term3_2_0 = ((double)dd * term3_0_0);
            termMon_2_0 = termMon_1_0 * termMon_0_0;
            /* Ciclo 3: formula parabolica */
            q_nuevo = qi + (term3_2_0) * (term2_2_0 + term1_2_0);

            /* Ciclo 4: si no es monotona, formula lineal */
            if (!(qim1 < q_nuevo && q_nuevo < qip1)) {
                q_nuevo = qi + termMon_2_0;
            }
        }

        q[i] = q_nuevo;
        n[i] += dd;
    }
}
