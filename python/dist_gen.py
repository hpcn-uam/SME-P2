#
# Project: SME-P2
#
# Authors : Renzo Rubiño and Gustavo Sutter
# Universidad Autónoma de Madrid
# This work has been partially supported by the Madrid Regional Government 
# (Comunidad de Madrid) through the Industrial Doctorates grant program 
# (Ref. IND2025/TIC-36481).
#
# Last review: 2026-12-13, by Renzo Rubiño.
#
# Copyright (C) 2026 Renzo Rubiño and Gustavo Sutter
# SPDX-License-Identifier: GPL-3.0-or-later
#
# This program is free software: you can redistribute it and/or modify
# it under the terms of the GNU General Public License as published by
# the Free Software Foundation, either version 3 of the License, or
# (at your option) any later version.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
# GNU General Public License for more details.
#
# You should have received a copy of the GNU General Public License
# along with this program. If not, see <https://www.gnu.org/licenses/>.
#
# ============================================================================
# dist_gen.py -- Generadores de archivos de estimulo: enteros sin signo de
# 'bits' bits en hexadecimal, separados por 'separator'. Todos comparten la
# misma firma; los parametros que no usa una distribucion se ignoran.
# ============================================================================
import numpy as np


__all__ = [
    "generate_normal_file",
    "generate_uniform_file",
    "generate_exponential_file",
    "generate_ramp_file",
]


def generate_normal_file(filename="datos.txt", num_samples=1000, bits=16,
    mean=None, stddev=None, separator="\n", uppercase=True, saturate=True,):

    if mean is None:
        mean = 2 ** (bits - 1)

    if stddev is None:
        stddev = 2 ** (bits - 4)

    max_value = (1 << bits) - 1
    min_value = 0

    values = np.random.normal(mean, stddev, num_samples)

    values = np.rint(values).astype(np.int64)

    if saturate:
        values = np.clip(values, min_value, max_value)

    hex_digits = (bits + 3) // 4

    fmt = f"0{hex_digits}X" if uppercase else f"0{hex_digits}x"

    with open(filename, "w") as f:
        f.write(separator.join(format(v, fmt) for v in values))


def generate_uniform_file(filename="datos.txt", num_samples=1000, bits=16,
    mean=None, stddev=None, separator="\n", uppercase=True, saturate=True,):

    max_value = (1 << bits) - 1
    min_value = 0

    values = np.random.randint(min_value, max_value + 1, num_samples, dtype=np.int64)

    if saturate:
        values = np.clip(values, min_value, max_value)

    hex_digits = (bits + 3) // 4

    fmt = f"0{hex_digits}X" if uppercase else f"0{hex_digits}x"

    with open(filename, "w") as f:
        f.write(separator.join(format(v, fmt) for v in values))


def generate_ramp_file(filename="datos.txt", num_samples=1000, bits=16,
    mean=None, stddev=None, separator="\n", uppercase=True, saturate=True,):

    max_value = 1 << bits

    # 0, 1, ..., 2^bits - 1, 0, 1, ...
    values = np.arange(num_samples, dtype=np.int64) % max_value

    hex_digits = (bits + 3) // 4
    fmt = f"0{hex_digits}X" if uppercase else f"0{hex_digits}x"

    with open(filename, "w") as f:
        f.write(separator.join(format(v, fmt) for v in values))


def generate_exponential_file(filename="datos.txt", num_samples=1000, bits=16,
    mean=None, stddev=None, separator="\n", uppercase=True, saturate=True,):

    if mean is None:
        mean = 2 ** (bits - 4)

    max_value = (1 << bits) - 1
    min_value = 0

    values = np.random.exponential(scale=mean, size=num_samples)

    values = np.rint(values).astype(np.int64)

    if saturate:
        values = np.clip(values, min_value, max_value)

    hex_digits = (bits + 3) // 4

    fmt = f"0{hex_digits}X" if uppercase else f"0{hex_digits}x"

    with open(filename, "w") as f:
        f.write(separator.join(format(v, fmt) for v in values))
