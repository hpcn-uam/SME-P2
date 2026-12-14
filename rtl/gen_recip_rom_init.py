#!/usr/bin/env python3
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
# gen_recip_rom_init.py -- Genera recip_rom_init.mem (hex, un valor por linea)
# con la tabla de reciprocos normalizados de recip_rom.v.
#
# Cada denominador D >= 1 se escribe como D = m * 2^e, con m en [1, 2); la ROM
# guarda 1/m y p2_mark_pipeline.v aplica 2^-e con un desplazamiento. La
# direccion a son los ADDR_WIDTH bits bajo el primer 1 de D:
#     m = 1 + a / 2^ADDR_WIDTH
# Contenido, en Q0.DATA_WIDTH:
#     a >= 1:  round(2^DATA_WIDTH / m)
#     a = 0:   2^(DATA_WIDTH-1)   (1.0 no cabe: se guarda 0.5 y el pipeline
#                                  desplaza un bit menos; 1/2^k queda exacto)
# El numero de lineas (2^ADDR_WIDTH) debe coincidir con ROM_DEPTH.
#
# Uso: python3 gen_recip_rom_init.py --addr-width 10 --data-width 12 -o recip_rom_init.mem
# ============================================================================
import argparse


def recip_value(addr, addr_width, data_width):
    """round(2^scale / m) en aritmetica entera, con scale = data_width
    (o data_width - 1 en la direccion 0)."""
    scale_bits = data_width - 1 if addr == 0 else data_width
    num = 1 << (scale_bits + addr_width)
    den = (1 << addr_width) + addr
    return (2 * num + den) // (2 * den)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--addr-width", type=int, default=10,
                    help="bits de direccion (= ROM_ADDR_WIDTH)")
    ap.add_argument("--data-width", type=int, default=12,
                    help="bits de cada palabra, todos fraccionarios (= ROM_DATA_WIDTH)")
    ap.add_argument("-o", "--output", default="verilog_norm/recip_rom_init.mem")
    args = ap.parse_args()

    depth      = 1 << args.addr_width
    hex_digits = (args.data_width + 3) // 4

    with open(args.output, "w") as f:
        for addr in range(depth):
            val = recip_value(addr, args.addr_width, args.data_width)
            f.write(f"{val:0{hex_digits}x}\n")

    print(f"Escritas {depth} direcciones en {args.output} "
          f"(1/m normalizado, Q0.{args.data_width})")


if __name__ == "__main__":
    main()
