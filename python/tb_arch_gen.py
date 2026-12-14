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
# tb_arch_gen.py -- Genera los estimulos stimulus_32_norm/stimulus_<i>.txt
# (normal de BITS bits) que usan code_test.c y los testbenches.
# ============================================================================
import argparse
import dist_gen

BITS   = 32
MEAN   = 50000
STDDEV = 1000

parser = argparse.ArgumentParser()
parser.add_argument("-n", "--samples", type=int, default=131077,
                     help="Numero de muestras por archivo")
parser.add_argument("-N", "--num-files", type=int, default=100,
                     help="Numero de archivos stimulus_{i}.txt a generar")
parser.add_argument("--start", type=int, default=0,
                     help="Indice inicial de i (por defecto 0)")

args = parser.parse_args()

for i in range(args.start, args.start + args.num_files):

    filename = f"stimulus_32_norm/stimulus_{i}.txt"

    dist_gen.generate_normal_file(
        filename=filename,
        num_samples=args.samples,
        bits=BITS,
        mean=MEAN,
        stddev=STDDEV,
        separator="\n",
    )

    print(f"Generado {filename} con {args.samples} muestras.")

print(f"Total: {args.num_files} archivos generados.")
