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
 * p_square.h -- Algoritmo P^2 (Jain & Chlamtac, 1985) para la mediana
 * (p = 0.5). El estado son tres arreglos de 5 elementos: q (alturas),
 * n (posiciones) y np (posiciones deseadas).
 */

#ifndef P_SQUARE_H
#define P_SQUARE_H

#include <stdint.h>

#ifndef NUM_MARCADORES
#define NUM_MARCADORES 5
#endif

void inicializar_marcadores(double muestras_iniciales[NUM_MARCADORES],
                            double q[NUM_MARCADORES],
                            uint32_t n[NUM_MARCADORES],
                            double np[NUM_MARCADORES]);

void p2_actualizar(double x,
                   double q[NUM_MARCADORES],
                   uint32_t n[NUM_MARCADORES],
                   double np[NUM_MARCADORES]);

#endif
