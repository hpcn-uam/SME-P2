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
// p2_act.v -- Un paso completo del P^2 (5 marcadores) para la muestra x_i,
// con II = 1 y latencia 2 + MARKER_LATENCY:
//   _r1  paso A: celda k de x o reemplazo de q0/q4
//   _r2  pasos B y C: n[i]++ para i > k, np[i] += i (dn escalado)
//   ...  marcadores 1..3 en tres p2_mark_pipeline; q0/q4/n0/n4/np* se
//        retrasan MARKER_LATENCY ciclos para salir alineados
// MARKER_LATENCY debe ser igual a LATENCY de p2_mark_pipeline.
// ============================================================================

module p2_act #(
    parameter integer N_WIDTH        = 10,
    parameter integer SCALE_BITS     = 2,
    parameter integer NP_WIDTH       = N_WIDTH + SCALE_BITS,
    parameter integer Q_WIDTH        = 16,
    parameter integer ROM_DEPTH      = 1024,
    parameter integer ROM_ADDR_WIDTH = 10,
    parameter integer ROM_DATA_WIDTH = 12,
    parameter         ROM_INIT_FILE  = "recip_rom_init.mem",
    parameter integer MARKER_LATENCY = 6,
    parameter integer TERM_FRAC      = 8
)(
    input  wire                       clk,
    input  wire                       rst_n,

    input  wire                       valid_in,
    input  wire        [Q_WIDTH-1:0]  x_i,

    input  wire        [Q_WIDTH-1:0]  q0_i, q1_i, q2_i, q3_i, q4_i,
    input  wire        [N_WIDTH-1:0]  n0_i, n1_i, n2_i, n3_i, n4_i,
    input  wire        [NP_WIDTH-1:0] np0_i, np1_i, np2_i, np3_i, np4_i,

    output wire                       valid_out,
    output wire        [Q_WIDTH-1:0]  q0_o, q1_o, q2_o, q3_o, q4_o,
    output wire        [N_WIDTH-1:0]  n0_o, n1_o, n2_o, n3_o, n4_o,
    output wire        [NP_WIDTH-1:0] np0_o, np1_o, np2_o, np3_o, np4_o
);

    // ------------------------------------------------------------------
    // Paso A
    // ------------------------------------------------------------------
    wire lt0 = (x_i < q0_i);
    wire ge4 = (x_i >= q4_i);
    wire c0  = (q0_i <= x_i) && (x_i < q1_i);
    wire c1  = (q1_i <= x_i) && (x_i < q2_i);
    wire c2  = (q2_i <= x_i) && (x_i < q3_i);
    wire c3  = (q3_i <= x_i) && (x_i < q4_i);

    wire [1:0] k_found_w = c0 ? 2'd0 : c1 ? 2'd1 : c2 ? 2'd2 : c3 ? 2'd3 : 2'd0;
    wire [1:0] k_w       = lt0 ? 2'd0 : (ge4 ? 2'd3 : k_found_w);

    wire [Q_WIDTH-1:0] q0_stepA_w = lt0 ? x_i : q0_i;
    wire [Q_WIDTH-1:0] q4_stepA_w = ge4 ? x_i : q4_i;

    reg                 valid_r1;
    reg  [1:0]          k_r1;
    reg  [Q_WIDTH-1:0]  q0_r1, q1_r1, q2_r1, q3_r1, q4_r1;
    reg         [N_WIDTH-1:0]  n0_r1, n1_r1, n2_r1, n3_r1, n4_r1;
    reg         [NP_WIDTH-1:0] np0_r1, np1_r1, np2_r1, np3_r1, np4_r1;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            valid_r1 <= 1'b0;
            k_r1     <= 2'd0;
            q0_r1    <= {Q_WIDTH{1'b0}};
            q1_r1    <= {Q_WIDTH{1'b0}};
            q2_r1    <= {Q_WIDTH{1'b0}};
            q3_r1    <= {Q_WIDTH{1'b0}};
            q4_r1    <= {Q_WIDTH{1'b0}};
            n0_r1    <= {N_WIDTH{1'b0}};
            n1_r1    <= {N_WIDTH{1'b0}};
            n2_r1    <= {N_WIDTH{1'b0}};
            n3_r1    <= {N_WIDTH{1'b0}};
            n4_r1    <= {N_WIDTH{1'b0}};
            np0_r1   <= {NP_WIDTH{1'b0}};
            np1_r1   <= {NP_WIDTH{1'b0}};
            np2_r1   <= {NP_WIDTH{1'b0}};
            np3_r1   <= {NP_WIDTH{1'b0}};
            np4_r1   <= {NP_WIDTH{1'b0}};
        end else begin
            valid_r1 <= valid_in;
            k_r1     <= k_w;
            q0_r1    <= q0_stepA_w;
            q1_r1    <= q1_i;
            q2_r1    <= q2_i;
            q3_r1    <= q3_i;
            q4_r1    <= q4_stepA_w;
            n0_r1    <= n0_i;
            n1_r1    <= n1_i;
            n2_r1    <= n2_i;
            n3_r1    <= n3_i;
            n4_r1    <= n4_i;
            np0_r1   <= np0_i;
            np1_r1   <= np1_i;
            np2_r1   <= np2_i;
            np3_r1   <= np3_i;
            np4_r1   <= np4_i;
        end
    end

    // ------------------------------------------------------------------
    // Pasos B y C (n0 nunca cambia, n4 siempre se incrementa)
    // ------------------------------------------------------------------
    wire [N_WIDTH-1:0] n1_stepB_w = n1_r1 + ((k_r1 < 2'd1) ? {{(N_WIDTH-1){1'b0}},1'b1} : {N_WIDTH{1'b0}});
    wire [N_WIDTH-1:0] n2_stepB_w = n2_r1 + ((k_r1 < 2'd2) ? {{(N_WIDTH-1){1'b0}},1'b1} : {N_WIDTH{1'b0}});
    wire [N_WIDTH-1:0] n3_stepB_w = n3_r1 + ((k_r1 < 2'd3) ? {{(N_WIDTH-1){1'b0}},1'b1} : {N_WIDTH{1'b0}});
    wire [N_WIDTH-1:0] n4_stepB_w = n4_r1 + {{(N_WIDTH-1){1'b0}},1'b1};

    wire [NP_WIDTH-1:0] np0_stepC_w = np0_r1;                                   // dn = 0
    wire [NP_WIDTH-1:0] np1_stepC_w = np1_r1 + {{(N_WIDTH-1){1'b0}}, 3'b001};   // dn = 0.25
    wire [NP_WIDTH-1:0] np2_stepC_w = np2_r1 + {{(N_WIDTH-1){1'b0}}, 3'b010};   // dn = 0.5
    wire [NP_WIDTH-1:0] np3_stepC_w = np3_r1 + {{(N_WIDTH-1){1'b0}}, 3'b011};   // dn = 0.75
    wire [NP_WIDTH-1:0] np4_stepC_w = np4_r1 + {{(N_WIDTH-1){1'b0}}, 3'b100};   // dn = 1

    reg                 valid_r2;
    reg  [Q_WIDTH-1:0]  q0_r2,  q1_r2,  q2_r2,  q3_r2,  q4_r2;
    reg  [N_WIDTH-1:0]  n0_r2,  n1_r2,  n2_r2,  n3_r2,  n4_r2;
    reg  [NP_WIDTH-1:0] np0_r2, np1_r2, np2_r2, np3_r2, np4_r2;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            valid_r2 <= 1'b0;
            q0_r2    <= {Q_WIDTH{1'b0}};
            q1_r2    <= {Q_WIDTH{1'b0}};
            q2_r2    <= {Q_WIDTH{1'b0}};
            q3_r2    <= {Q_WIDTH{1'b0}};
            q4_r2    <= {Q_WIDTH{1'b0}};
            n0_r2    <= {N_WIDTH{1'b0}};
            n1_r2    <= {N_WIDTH{1'b0}};
            n2_r2    <= {N_WIDTH{1'b0}};
            n3_r2    <= {N_WIDTH{1'b0}};
            n4_r2    <= {N_WIDTH{1'b0}};
            np0_r2   <= {NP_WIDTH{1'b0}};
            np1_r2   <= {NP_WIDTH{1'b0}};
            np2_r2   <= {NP_WIDTH{1'b0}};
            np3_r2   <= {NP_WIDTH{1'b0}};
            np4_r2   <= {NP_WIDTH{1'b0}};
        end else begin
            valid_r2 <= valid_r1;
            q0_r2    <= q0_r1;
            q1_r2    <= q1_r1;
            q2_r2    <= q2_r1;
            q3_r2    <= q3_r1;
            q4_r2    <= q4_r1;
            n0_r2    <= n0_r1;
            n1_r2    <= n1_stepB_w;
            n2_r2    <= n2_stepB_w;
            n3_r2    <= n3_stepB_w;
            n4_r2    <= n4_stepB_w;
            np0_r2   <= np0_stepC_w;
            np1_r2   <= np1_stepC_w;
            np2_r2   <= np2_stepC_w;
            np3_r2   <= np3_stepC_w;
            np4_r2   <= np4_stepC_w;
        end
    end

    // ------------------------------------------------------------------
    // Marcadores internos. valid_out se toma del marcador 1: los tres y la
    // cadena de retardo comparten entrada y latencia.
    // ------------------------------------------------------------------
    wire                      valid_m1;
    wire        [Q_WIDTH-1:0] q1_marker_o, q2_marker_o, q3_marker_o;
    wire        [N_WIDTH-1:0] n1_marker_o, n2_marker_o, n3_marker_o;

    p2_mark_pipeline #(
        .N_WIDTH        (N_WIDTH),
        .SCALE_BITS     (SCALE_BITS),
        .Q_WIDTH        (Q_WIDTH),
        .ROM_DEPTH      (ROM_DEPTH),
        .ROM_ADDR_WIDTH (ROM_ADDR_WIDTH),
        .ROM_DATA_WIDTH (ROM_DATA_WIDTH),
        .ROM_INIT_FILE  (ROM_INIT_FILE),
        .LATENCY        (MARKER_LATENCY),
        .TERM_FRAC      (TERM_FRAC)
    ) mark_1 (
        .clk       (clk),
        .rst_n     (rst_n),
        .valid_in  (valid_r2),
        .np_i      (np1_r2),
        .n_im1     (n0_r2),
        .n_i       (n1_r2),
        .n_ip1     (n2_r2),
        .q_im1     (q0_r2),
        .q_i       (q1_r2),
        .q_ip1     (q2_r2),
        .valid_out (valid_m1),
        .q_out     (q1_marker_o),
        .n_out     (n1_marker_o)
    );

    p2_mark_pipeline #(
        .N_WIDTH        (N_WIDTH),
        .SCALE_BITS     (SCALE_BITS),
        .Q_WIDTH        (Q_WIDTH),
        .ROM_DEPTH      (ROM_DEPTH),
        .ROM_ADDR_WIDTH (ROM_ADDR_WIDTH),
        .ROM_DATA_WIDTH (ROM_DATA_WIDTH),
        .ROM_INIT_FILE  (ROM_INIT_FILE),
        .LATENCY        (MARKER_LATENCY),
        .TERM_FRAC      (TERM_FRAC)
    ) mark_2 (
        .clk       (clk),
        .rst_n     (rst_n),
        .valid_in  (valid_r2),
        .np_i      (np2_r2),
        .n_im1     (n1_r2),
        .n_i       (n2_r2),
        .n_ip1     (n3_r2),
        .q_im1     (q1_r2),
        .q_i       (q2_r2),
        .q_ip1     (q3_r2),
        .valid_out (),
        .q_out     (q2_marker_o),
        .n_out     (n2_marker_o)
    );

    p2_mark_pipeline #(
        .N_WIDTH        (N_WIDTH),
        .SCALE_BITS     (SCALE_BITS),
        .Q_WIDTH        (Q_WIDTH),
        .ROM_DEPTH      (ROM_DEPTH),
        .ROM_ADDR_WIDTH (ROM_ADDR_WIDTH),
        .ROM_DATA_WIDTH (ROM_DATA_WIDTH),
        .ROM_INIT_FILE  (ROM_INIT_FILE),
        .LATENCY        (MARKER_LATENCY),
        .TERM_FRAC      (TERM_FRAC)
    ) mark_3 (
        .clk       (clk),
        .rst_n     (rst_n),
        .valid_in  (valid_r2),
        .np_i      (np3_r2),
        .n_im1     (n2_r2),
        .n_i       (n3_r2),
        .n_ip1     (n4_r2),
        .q_im1     (q2_r2),
        .q_i       (q3_r2),
        .q_ip1     (q4_r2),
        .valid_out (),
        .q_out     (q3_marker_o),
        .n_out     (n3_marker_o)
    );

    // ------------------------------------------------------------------
    // Retardo de lo que no pasa por los marcadores
    // ------------------------------------------------------------------
    reg        [Q_WIDTH-1:0]  q0_byp    [0:MARKER_LATENCY-1];
    reg        [Q_WIDTH-1:0]  q4_byp    [0:MARKER_LATENCY-1];
    reg        [N_WIDTH-1:0]  n0_byp    [0:MARKER_LATENCY-1];
    reg        [N_WIDTH-1:0]  n4_byp    [0:MARKER_LATENCY-1];
    reg        [NP_WIDTH-1:0] np0_byp   [0:MARKER_LATENCY-1];
    reg        [NP_WIDTH-1:0] np1_byp   [0:MARKER_LATENCY-1];
    reg        [NP_WIDTH-1:0] np2_byp   [0:MARKER_LATENCY-1];
    reg        [NP_WIDTH-1:0] np3_byp   [0:MARKER_LATENCY-1];
    reg        [NP_WIDTH-1:0] np4_byp   [0:MARKER_LATENCY-1];
    integer k;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            for (k = 0; k < MARKER_LATENCY; k = k + 1) begin
                q0_byp[k]    <= {Q_WIDTH{1'b0}};
                q4_byp[k]    <= {Q_WIDTH{1'b0}};
                n0_byp[k]    <= {N_WIDTH{1'b0}};
                n4_byp[k]    <= {N_WIDTH{1'b0}};
                np0_byp[k]   <= {NP_WIDTH{1'b0}};
                np1_byp[k]   <= {NP_WIDTH{1'b0}};
                np2_byp[k]   <= {NP_WIDTH{1'b0}};
                np3_byp[k]   <= {NP_WIDTH{1'b0}};
                np4_byp[k]   <= {NP_WIDTH{1'b0}};
            end
        end else begin
            q0_byp[0]    <= q0_r2;
            q4_byp[0]    <= q4_r2;
            n0_byp[0]    <= n0_r2;
            n4_byp[0]    <= n4_r2;
            np0_byp[0]   <= np0_r2;
            np1_byp[0]   <= np1_r2;
            np2_byp[0]   <= np2_r2;
            np3_byp[0]   <= np3_r2;
            np4_byp[0]   <= np4_r2;
            for (k = 1; k < MARKER_LATENCY; k = k + 1) begin
                q0_byp[k]    <= q0_byp[k-1];
                q4_byp[k]    <= q4_byp[k-1];
                n0_byp[k]    <= n0_byp[k-1];
                n4_byp[k]    <= n4_byp[k-1];
                np0_byp[k]   <= np0_byp[k-1];
                np1_byp[k]   <= np1_byp[k-1];
                np2_byp[k]   <= np2_byp[k-1];
                np3_byp[k]   <= np3_byp[k-1];
                np4_byp[k]   <= np4_byp[k-1];
            end
        end
    end

    assign valid_out = valid_m1;

    assign q0_o = q0_byp[MARKER_LATENCY-1];
    assign q1_o = q1_marker_o;
    assign q2_o = q2_marker_o;
    assign q3_o = q3_marker_o;
    assign q4_o = q4_byp[MARKER_LATENCY-1];

    assign n0_o = n0_byp[MARKER_LATENCY-1];
    assign n1_o = n1_marker_o;
    assign n2_o = n2_marker_o;
    assign n3_o = n3_marker_o;
    assign n4_o = n4_byp[MARKER_LATENCY-1];

    assign np0_o = np0_byp[MARKER_LATENCY-1];
    assign np1_o = np1_byp[MARKER_LATENCY-1];
    assign np2_o = np2_byp[MARKER_LATENCY-1];
    assign np3_o = np3_byp[MARKER_LATENCY-1];
    assign np4_o = np4_byp[MARKER_LATENCY-1];

endmodule
