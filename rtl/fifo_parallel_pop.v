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
// fifo_parallel_pop.v -- FIFO sincrona FWFT que, ademas de la lectura simple,
// permite sacar los D datos mas viejos en un solo ciclo (dout_par_flat,
// elemento 0 = el mas viejo en los bits bajos). Si se piden ambas lecturas a
// la vez, la paralela tiene prioridad.
// ============================================================================

module fifo_parallel_pop #(
    parameter integer WIDTH      = 16,
    parameter integer DEPTH      = 32,  // potencia de 2
    parameter integer D          = 5,   // datos de la lectura paralela
    parameter integer ADDR_WIDTH = 5    // log2(DEPTH)
)(
    input  wire                   clk,
    input  wire                   rst_n,

    input  wire                   wr_en,
    input  wire [WIDTH-1:0]       din,
    output wire                   full,

    input  wire                   rd_en,
    output wire [WIDTH-1:0]       dout,
    output wire                   empty,

    input  wire                   par_rd_en,
    output wire [D*WIDTH-1:0]     dout_par_flat,
    output wire                   par_valid       // hay al menos D datos
);

    // Lectura combinacional en D direcciones: memoria distribuida (LUTRAM)
    reg [WIDTH-1:0] mem [0:DEPTH-1];

    integer i;
    initial begin
        for (i = 0; i < DEPTH; i = i + 1)
            mem[i] = {WIDTH{1'b0}};
    end

    reg [ADDR_WIDTH-1:0] wr_ptr, rd_ptr;
    reg [ADDR_WIDTH:0]   count;

    assign full       = (count == DEPTH);
    assign empty      = (count == 0);
    assign par_valid  = (count >= D);

    assign dout = mem[rd_ptr];

    genvar gi;
    generate
        for (gi = 0; gi < D; gi = gi + 1) begin : gen_par_read
            wire [ADDR_WIDTH-1:0] par_addr = rd_ptr + gi;   // modulo DEPTH
            assign dout_par_flat[gi*WIDTH +: WIDTH] = mem[par_addr];
        end
    endgenerate

    wire do_write       = wr_en && !full;
    wire do_par_read    = par_rd_en && par_valid;
    wire do_single_read = !do_par_read && rd_en && !empty;

    reg [ADDR_WIDTH:0] count_next;
    always @* begin
        if (do_par_read) begin
            count_next = do_write ? (count - D + 1) : (count - D);
        end else if (do_single_read) begin
            count_next = do_write ? count : (count - 1);
        end else begin
            count_next = do_write ? (count + 1) : count;
        end
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            wr_ptr <= {ADDR_WIDTH{1'b0}};
            rd_ptr <= {ADDR_WIDTH{1'b0}};
            count  <= {(ADDR_WIDTH+1){1'b0}};
        end else begin
            if (do_write) begin
                mem[wr_ptr] <= din;
                wr_ptr <= wr_ptr + 1'b1;
            end

            if (do_par_read) begin
                rd_ptr <= rd_ptr + D;
            end else if (do_single_read) begin
                rd_ptr <= rd_ptr + 1'b1;
            end

            count <= count_next;
        end
    end

endmodule
