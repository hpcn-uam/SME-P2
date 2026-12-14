//
// Project: SME-P2
//
// Authors : Renzo Rubiño and Gustavo Sutter
// Universidad Autónoma de Madrid
// This work has been partially supported by the Madrid Regional Government 
// (Comunidad de Madrid) through the Industrial Doctorates grant program 
// (Ref. IND2025/TIC-36481).
//
// Last review: 2026-12-13, by Renzo Rubiño.
//
// Copyright (C) 2026 Renzo Rubiño and Gustavo Sutter
// SPDX-License-Identifier: GPL-3.0-or-later
//
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.
//
// This program is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
// GNU General Public License for more details.
//
// You should have received a copy of the GNU General Public License
// along with this program. If not, see <https://www.gnu.org/licenses/>.
//
// ============================================================================
// recip_rom.v -- ROM con dos puertos de lectura independientes y latencia 1,
// con la tabla de reciprocos normalizados 1/m, m = 1 + addr/DEPTH
// (contenido: gen_recip_rom_init.py).
// ============================================================================

module recip_rom #(
    parameter integer DEPTH      = 1024,                 // = 2^ADDR_WIDTH
    parameter integer DATA_WIDTH = 16,                   // todos los bits fraccionarios
    parameter integer ADDR_WIDTH = 10,
    parameter         INIT_FILE  = "recip_rom_init.mem"
)(
    input  wire                    clk,

    input  wire [ADDR_WIDTH-1:0]   addr_a,
    output reg  [DATA_WIDTH-1:0]   dout_a,

    input  wire [ADDR_WIDTH-1:0]   addr_b,
    output reg  [DATA_WIDTH-1:0]   dout_b
);

    (* rom_style = "block" *)
    reg [DATA_WIDTH-1:0] mem [0:DEPTH-1];

    initial begin
        if (INIT_FILE != "") begin
            $readmemh(INIT_FILE, mem);
        end
    end

    always @(posedge clk) begin
        dout_a <= mem[addr_a];
    end

    always @(posedge clk) begin
        dout_b <= mem[addr_b];
    end

endmodule
