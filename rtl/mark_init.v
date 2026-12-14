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
// mark_init.v -- Estado inicial del P^2: ordena las 5 primeras muestras con
// una red de 9 comparadores en 5 etapas (una por ciclo, II = 1) y entrega
// q = muestras ordenadas, n = 1..5 y np = (1..5) << SCALE_BITS.
//
// Red (el comparador (i,j) deja el menor en i):
//   (0,1) | (0,2),(1,3) | (0,1),(2,4) | (1,2),(3,4) | (0,1),(2,3)
// ============================================================================

module mark_init #(
    parameter integer Q_WIDTH    = 16,
    parameter integer N_WIDTH    = 10,
    parameter integer SCALE_BITS = 2,   // np en unidades de 2^-SCALE_BITS
    parameter integer NP_WIDTH   = N_WIDTH + SCALE_BITS
)(
    input  wire                clk,
    input  wire                rst_n,

    input  wire                valid_in,
    input  wire [Q_WIDTH-1:0]  m0_i, m1_i, m2_i, m3_i, m4_i,

    output wire                valid_out,
    output wire [Q_WIDTH-1:0]  q0_o,  q1_o,  q2_o,  q3_o,  q4_o,
    output wire [N_WIDTH-1:0]  n0_o,  n1_o,  n2_o,  n3_o,  n4_o,
    output wire [NP_WIDTH-1:0] np0_o, np1_o, np2_o, np3_o, np4_o
);

    assign n0_o = 1;
    assign n1_o = 2;
    assign n2_o = 3;
    assign n3_o = 4;
    assign n4_o = 5;

    assign np0_o = (1 <<< SCALE_BITS);
    assign np1_o = (2 <<< SCALE_BITS);
    assign np2_o = (3 <<< SCALE_BITS);
    assign np3_o = (4 <<< SCALE_BITS);
    assign np4_o = (5 <<< SCALE_BITS);

    // Etapa 1: (0,1)
    wire [Q_WIDTH-1:0] e1_0 = (m0_i > m1_i) ? m1_i : m0_i;
    wire [Q_WIDTH-1:0] e1_1 = (m0_i > m1_i) ? m0_i : m1_i;

    reg                valid_s1;
    reg  [Q_WIDTH-1:0] s1_0, s1_1, s1_2, s1_3, s1_4;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            valid_s1 <= 1'b0;
            s1_0     <= {Q_WIDTH{1'b0}};
            s1_1     <= {Q_WIDTH{1'b0}};
            s1_2     <= {Q_WIDTH{1'b0}};
            s1_3     <= {Q_WIDTH{1'b0}};
            s1_4     <= {Q_WIDTH{1'b0}};
        end else begin
            valid_s1 <= valid_in;
            s1_0 <= e1_0;
            s1_1 <= e1_1;
            s1_2 <= m2_i;
            s1_3 <= m3_i;
            s1_4 <= m4_i;
        end
    end

    // Etapa 2: (0,2), (1,3)
    wire [Q_WIDTH-1:0] e2_0 = (s1_0 > s1_2) ? s1_2 : s1_0;
    wire [Q_WIDTH-1:0] e2_2 = (s1_0 > s1_2) ? s1_0 : s1_2;
    wire [Q_WIDTH-1:0] e2_1 = (s1_1 > s1_3) ? s1_3 : s1_1;
    wire [Q_WIDTH-1:0] e2_3 = (s1_1 > s1_3) ? s1_1 : s1_3;

    reg                valid_s2;
    reg  [Q_WIDTH-1:0] s2_0, s2_1, s2_2, s2_3, s2_4;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            valid_s2 <= 1'b0;
            s2_0     <= {Q_WIDTH{1'b0}};
            s2_1     <= {Q_WIDTH{1'b0}};
            s2_2     <= {Q_WIDTH{1'b0}};
            s2_3     <= {Q_WIDTH{1'b0}};
            s2_4     <= {Q_WIDTH{1'b0}};
        end else begin
            valid_s2 <= valid_s1;
            s2_0 <= e2_0;
            s2_1 <= e2_1;
            s2_2 <= e2_2;
            s2_3 <= e2_3;
            s2_4 <= s1_4;
        end
    end

    // Etapa 3: (0,1), (2,4)
    wire [Q_WIDTH-1:0] e3_0 = (s2_0 > s2_1) ? s2_1 : s2_0;
    wire [Q_WIDTH-1:0] e3_1 = (s2_0 > s2_1) ? s2_0 : s2_1;
    wire [Q_WIDTH-1:0] e3_2 = (s2_2 > s2_4) ? s2_4 : s2_2;
    wire [Q_WIDTH-1:0] e3_4 = (s2_2 > s2_4) ? s2_2 : s2_4;

    reg                valid_s3;
    reg  [Q_WIDTH-1:0] s3_0, s3_1, s3_2, s3_3, s3_4;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            valid_s3 <= 1'b0;
            s3_0     <= {Q_WIDTH{1'b0}};
            s3_1     <= {Q_WIDTH{1'b0}};
            s3_2     <= {Q_WIDTH{1'b0}};
            s3_3     <= {Q_WIDTH{1'b0}};
            s3_4     <= {Q_WIDTH{1'b0}};
        end else begin
            valid_s3 <= valid_s2;
            s3_0 <= e3_0;
            s3_1 <= e3_1;
            s3_2 <= e3_2;
            s3_3 <= s2_3;
            s3_4 <= e3_4;
        end
    end

    // Etapa 4: (1,2), (3,4)
    wire [Q_WIDTH-1:0] e4_1 = (s3_1 > s3_2) ? s3_2 : s3_1;
    wire [Q_WIDTH-1:0] e4_2 = (s3_1 > s3_2) ? s3_1 : s3_2;
    wire [Q_WIDTH-1:0] e4_3 = (s3_3 > s3_4) ? s3_4 : s3_3;
    wire [Q_WIDTH-1:0] e4_4 = (s3_3 > s3_4) ? s3_3 : s3_4;

    reg                valid_s4;
    reg  [Q_WIDTH-1:0] s4_0, s4_1, s4_2, s4_3, s4_4;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            valid_s4 <= 1'b0;
            s4_0     <= {Q_WIDTH{1'b0}};
            s4_1     <= {Q_WIDTH{1'b0}};
            s4_2     <= {Q_WIDTH{1'b0}};
            s4_3     <= {Q_WIDTH{1'b0}};
            s4_4     <= {Q_WIDTH{1'b0}};
        end else begin
            valid_s4 <= valid_s3;
            s4_0 <= s3_0;
            s4_1 <= e4_1;
            s4_2 <= e4_2;
            s4_3 <= e4_3;
            s4_4 <= e4_4;
        end
    end

    // Etapa 5: (0,1), (2,3)
    wire [Q_WIDTH-1:0] e5_0 = (s4_0 > s4_1) ? s4_1 : s4_0;
    wire [Q_WIDTH-1:0] e5_1 = (s4_0 > s4_1) ? s4_0 : s4_1;
    wire [Q_WIDTH-1:0] e5_2 = (s4_2 > s4_3) ? s4_3 : s4_2;
    wire [Q_WIDTH-1:0] e5_3 = (s4_2 > s4_3) ? s4_2 : s4_3;

    reg                valid_s5;
    reg  [Q_WIDTH-1:0] s5_0, s5_1, s5_2, s5_3, s5_4;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            valid_s5 <= 1'b0;
            s5_0     <= {Q_WIDTH{1'b0}};
            s5_1     <= {Q_WIDTH{1'b0}};
            s5_2     <= {Q_WIDTH{1'b0}};
            s5_3     <= {Q_WIDTH{1'b0}};
            s5_4     <= {Q_WIDTH{1'b0}};
        end else begin
            valid_s5 <= valid_s4;
            s5_0 <= e5_0;
            s5_1 <= e5_1;
            s5_2 <= e5_2;
            s5_3 <= e5_3;
            s5_4 <= s4_4;
        end
    end

    assign valid_out = valid_s5;
    assign q0_o = s5_0;
    assign q1_o = s5_1;
    assign q2_o = s5_2;
    assign q3_o = s5_3;
    assign q4_o = s5_4;

endmodule
