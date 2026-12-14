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
// median_buck_windowed.v (modulo median_buck_wind) -- Mediana aproximada con
// un histograma de NUM_BUCKETS contadores de REGS_WIDTH bits en BRAM. El
// bucket de una muestra son sus BUCKET_BITS bits mas significativos.
//
// Acumulacion (una muestra por ciclo): lectura (2 ciclos) -> +1 -> escritura.
// Si llega otra muestra al mismo bucket antes de terminar la escritura, la
// cuenta se toma de las escrituras previas (d3, d4): exacto con cualquier
// patron de llegada.
//
// Cada total_samples muestras (S_CALC) se recorre el histograma desde el
// bucket 0 hasta superar la mitad del total y se entrega el centro de ese
// bucket. Mientras tanto listo_o = 0 y las muestras se descartan.
//
// MODO_ACUMULATIVO:
//   0  ventanas independientes: el recorrido llega hasta el final borrando
//      cada bucket.
//   1  histograma acumulado desde el reset/frame_done: el recorrido termina
//      en el bucket de la mediana.
// Tras el reset o frame_done se borra la BRAM (S_BORRAR, NUM_BUCKETS ciclos).
// ============================================================================
`timescale 1ns / 1ps

module median_buck_wind #(
    parameter DATA_WIDTH       = 16,
    parameter REGS_WIDTH       = 36,    // contador = palabra de la BRAM
    parameter BUCKET_BITS      = 8,
    parameter NUM_BUCKETS      = 256,   // 2^BUCKET_BITS
    parameter MODO_ACUMULATIVO = 0
)(
    input  wire                    clk,
    input  wire                    rst_n,
    input  wire                    valid_in,
    input  wire                    frame_done,
    input  wire [DATA_WIDTH-1:0]   data_in,
    input  wire [REGS_WIDTH-1:0]   total_samples,   // muestras por ventana

    output reg                     valid_out,
    output reg  [DATA_WIDTH-1:0]   mediana_o,
    output wire                    listo_o          // 1: se aceptan muestras
);

    localparam REMAINING_BITS = DATA_WIDTH - BUCKET_BITS;

    generate
        if (NUM_BUCKETS != (1 << BUCKET_BITS)) begin : g_err_buckets
            ERROR_NUM_BUCKETS_debe_ser_2_elevado_a_BUCKET_BITS u_error ();
        end
        if (BUCKET_BITS < 2 || BUCKET_BITS > DATA_WIDTH) begin : g_err_bits
            ERROR_BUCKET_BITS_debe_estar_entre_2_y_DATA_WIDTH u_error ();
        end
    endgenerate

    localparam [1:0] S_BORRAR = 2'd0;
    localparam [1:0] S_ACUM   = 2'd1;
    localparam [1:0] S_CALC   = 2'd2;

    reg [1:0] state;

    assign listo_o = (state == S_ACUM);

    // Histograma: un puerto de escritura y uno de lectura con latencia 2
    (* ram_style = "block" *)
    reg [REGS_WIDTH-1:0] hist [0:NUM_BUCKETS-1];

    wire [BUCKET_BITS-1:0] rd_addr;
    reg  [REGS_WIDTH-1:0]  rd_q1;
    reg  [REGS_WIDTH-1:0]  rd_q2;

    reg                    wr_en;
    reg  [BUCKET_BITS-1:0] wr_addr;
    reg  [REGS_WIDTH-1:0]  wr_data;

    always @(posedge clk) begin
        if (wr_en)
            hist[wr_addr] <= wr_data;
    end

    always @(posedge clk) begin
        rd_q1 <= hist[rd_addr];
        rd_q2 <= rd_q1;
    end

    // Pipeline de acumulacion (v = valido, a = direccion, d = cuenta escrita)
    reg                    v0, v1, v2, v3, v4;
    reg [BUCKET_BITS-1:0]  a0, a1, a2, a3, a4;
    reg [REGS_WIDTH-1:0]   d3, d4;

    wire acepta = valid_in && listo_o;

    wire [BUCKET_BITS-1:0] data_in_idx = data_in[DATA_WIDTH-1 : DATA_WIDTH-BUCKET_BITS];

    // Cuenta actual del bucket a2: escritura reciente si la lectura aun no la ve
    wire [REGS_WIDTH-1:0] cuenta_ant = (v3 && a3 == a2) ? d3 :
                                       (v4 && a4 == a2) ? d4 : rd_q2;
    wire [REGS_WIDTH-1:0] cuenta_nueva = cuenta_ant + 1'b1;

    wire pendiente = v0 | v1 | v2;   // escrituras que la proxima lectura no veria

    // Recorrido del histograma
    reg [BUCKET_BITS-1:0]  clr_addr;
    reg [BUCKET_BITS-1:0]  scan_addr;
    reg                    scan_quedan;
    reg                    sv1, sv2;      // lecturas del recorrido en vuelo
    reg [BUCKET_BITS-1:0]  sa1, sa2;
    reg [REGS_WIDTH-1:0]   running_sum;
    reg                    encontrado;    // modo 0: mediana emitida, sigue el borrado

    reg [REGS_WIDTH-1:0]   sample_cnt;
    reg [REGS_WIDTH-1:0]   total_acum;    // modo 1: muestras desde el reset/frame_done

    // La lectura de la muestra entrante tiene prioridad sobre el recorrido
    assign rd_addr = v0 ? a0 : scan_addr;

    wire emite = (state == S_CALC) && scan_quedan && !pendiente;

    wire [REGS_WIDTH-1:0] base_umbral = (MODO_ACUMULATIVO != 0) ? total_acum : total_samples;
    wire [REGS_WIDTH-1:0] target_sum  = {1'b0, base_umbral[REGS_WIDTH-1:1]};

    wire                  consume     = (state == S_CALC) && sv2;
    wire [REGS_WIDTH-1:0] suma_cand   = running_sum + rd_q2;
    wire                  hit         = consume && !encontrado && (suma_cand >= target_sum);
    wire                  ultimo      = consume && (sa2 == NUM_BUCKETS - 1);
    wire                  fin_scan    = (MODO_ACUMULATIVO != 0) ? (hit || ultimo) : ultimo;

    // Centro del bucket sa2
    wire [DATA_WIDTH-1:0] estimated_val;
    generate
        if (REMAINING_BITS > 1) begin : g_est_mitad
            assign estimated_val = {sa2, 1'b1, {(REMAINING_BITS-1){1'b0}}};
        end else if (REMAINING_BITS == 1) begin : g_est_uno
            assign estimated_val = {sa2, 1'b1};
        end else begin : g_est_cero
            assign estimated_val = sa2;
        end
    endgenerate

    // Puerto de escritura
    always @(*) begin
        wr_en   = 1'b0;
        wr_addr = a2;
        wr_data = cuenta_nueva;
        if (state == S_BORRAR) begin
            wr_en   = 1'b1;
            wr_addr = clr_addr;
            wr_data = {REGS_WIDTH{1'b0}};
        end else if (v2) begin
            wr_en   = 1'b1;
        end else if (consume && MODO_ACUMULATIVO == 0) begin
            wr_en   = 1'b1;
            wr_addr = sa2;
            wr_data = {REGS_WIDTH{1'b0}};
        end
    end

    // Control
    always @(posedge clk) begin
        if (!rst_n) begin
            state       <= S_BORRAR;
            clr_addr    <= {BUCKET_BITS{1'b0}};
            {v0, v1, v2, v3, v4} <= 5'b0;
            sv1         <= 1'b0;
            sv2         <= 1'b0;
            scan_quedan <= 1'b0;
            sample_cnt  <= {REGS_WIDTH{1'b0}};
            running_sum <= {REGS_WIDTH{1'b0}};
            total_acum  <= {REGS_WIDTH{1'b0}};
            encontrado  <= 1'b0;
            valid_out   <= 1'b0;
            mediana_o   <= {DATA_WIDTH{1'b0}};
        end else begin
            valid_out <= 1'b0;

            v0 <= acepta;
            a0 <= data_in_idx;
            v1 <= v0;   a1 <= a0;
            v2 <= v1;   a2 <= a1;
            v3 <= v2;   a3 <= a2;   d3 <= cuenta_nueva;
            v4 <= v3;   a4 <= a3;   d4 <= d3;

            sv1 <= emite && !fin_scan;
            sa1 <= scan_addr;
            sv2 <= sv1 && !fin_scan;
            sa2 <= sa1;

            case (state)
                S_BORRAR: begin
                    clr_addr <= clr_addr + 1'b1;
                    if (clr_addr == NUM_BUCKETS - 1)
                        state <= S_ACUM;
                end

                S_ACUM: begin
                    if (acepta) begin
                        sample_cnt <= sample_cnt + 1'b1;
                        total_acum <= total_acum + 1'b1;

                        if (sample_cnt == total_samples - 1) begin
                            state       <= S_CALC;
                            sample_cnt  <= {REGS_WIDTH{1'b0}};
                            scan_addr   <= {BUCKET_BITS{1'b0}};
                            scan_quedan <= 1'b1;
                            running_sum <= {REGS_WIDTH{1'b0}};
                            encontrado  <= 1'b0;
                        end
                    end
                end

                S_CALC: begin
                    if (emite) begin
                        scan_addr <= scan_addr + 1'b1;
                        if (scan_addr == NUM_BUCKETS - 1)
                            scan_quedan <= 1'b0;
                    end

                    if (consume) begin
                        running_sum <= suma_cand;
                        // Sin hit en el ultimo bucket (total inconsistente) se entrega ese
                        if (hit || (ultimo && !encontrado)) begin
                            mediana_o  <= estimated_val;
                            valid_out  <= 1'b1;
                            encontrado <= 1'b1;
                        end
                    end

                    if (fin_scan) begin
                        scan_quedan <= 1'b0;
                        state       <= S_ACUM;
                    end
                end

                default: state <= S_BORRAR;
            endcase

            if (frame_done) begin
                state       <= S_BORRAR;
                clr_addr    <= {BUCKET_BITS{1'b0}};
                {v0, v1, v2, v3, v4} <= 5'b0;
                sv1         <= 1'b0;
                sv2         <= 1'b0;
                scan_quedan <= 1'b0;
                sample_cnt  <= {REGS_WIDTH{1'b0}};
                running_sum <= {REGS_WIDTH{1'b0}};
                total_acum  <= {REGS_WIDTH{1'b0}};
                mediana_o   <= {DATA_WIDTH{1'b0}};
            end
        end
    end

endmodule
