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
 * median.c -- Ver median.h.
 */

#include <stdint.h>
#include "median.h"

double mediana_histograma(const uint32_t *hist, uint32_t num_bins, uint32_t n_datos)
{
    uint32_t r_lo, r_hi, b;
    uint64_t acum = 0;
    int64_t  v_lo = -1, v_hi = -1;

    if (n_datos == 0)
        return 0.0;

    /* Rangos (desde 0) de los elementos centrales */
    r_lo = (n_datos - 1) / 2;
    r_hi = n_datos / 2;

    for (b = 0; b < num_bins; b++) {
        acum += hist[b];
        if (v_lo < 0 && acum > r_lo)
            v_lo = b;
        if (acum > r_hi) {
            v_hi = b;
            break;
        }
    }

    return ((double)v_lo + (double)v_hi) / 2.0;
}

uint32_t buckets_indice(double v, double min_value, double max_value, uint32_t num_buckets)
{
    double bucket_width = (double)(max_value - min_value + 1) / num_buckets;

    if (v < min_value)
        v = min_value;
    if (v > max_value)
        v = max_value;

    uint32_t bucket = (int)((v - min_value) / bucket_width);

    if (bucket >= num_buckets)
        bucket = num_buckets - 1;

    return bucket;
}

double buckets_median_hist(const uint32_t *hist, uint32_t num_buckets, uint32_t length,
                           double min_value, double max_value)
{
    if (length == 0 || num_buckets == 0)
        return 0;

    double   bucket_width  = (double)(max_value - min_value + 1) / num_buckets;
    uint32_t accum         = 0;
    uint32_t target        = length / 2;
    uint32_t median_bucket = 0;

    for (uint32_t i = 0; i < num_buckets; i++) {
        accum += hist[i];
        if (accum >= target) {
            median_bucket = i;
            break;
        }
    }

    return (double)(min_value + (((double)median_bucket + 0.5) * bucket_width));
}
