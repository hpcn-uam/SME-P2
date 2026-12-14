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
 * median.h -- Medianas a partir de histogramas mantenidos por el llamador.
 */

#ifndef MEDIAN_H
#define MEDIAN_H

#include <stdint.h>

/* Mediana exacta de n_datos enteros en [0, num_bins) a partir de su
 * histograma: elemento central (impar) o promedio de los dos centrales (par). */
double mediana_histograma(const uint32_t *hist, uint32_t num_bins, uint32_t n_datos);

/* Bucket de v en un histograma de num_buckets sobre [min_value, max_value]. */
uint32_t buckets_indice(double v, double min_value, double max_value, uint32_t num_buckets);

/* Mediana aproximada (centro del bucket que la contiene) de length muestras. */
double buckets_median_hist(const uint32_t *hist, uint32_t num_buckets, uint32_t length,
                           double min_value, double max_value);

#endif
