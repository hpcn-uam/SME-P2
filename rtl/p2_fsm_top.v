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
// p2_fsm_top.v -- Estimador de la mediana de un flujo con NUM_CONJ instancias
// logicas del P^2 en round-robin sobre un unico p2_act, y promedio final.
//
// Estados:
//   IDLE       espera valid_in
//   FIFO_INIT  acumula las 5 primeras muestras
//   MARK_INIT  mark_init ordena esas muestras y da el estado de partida
//   MEDIAN     alimenta p2_act; las primeras NUM_CONJ muestras parten del
//              estado de mark_init, el resto realimenta el de su conjunto
//              (muestra f -> conjunto f mod NUM_CONJ)
//   FIFO_CLR   valid_in = 0: vacia la FIFO y espera PA_LATENCY ciclos
//   MED_PROM   promedia los marcadores centrales de los NUM_CONJ conjuntos
//
// Realimentacion: cada conjunto vuelve a entrar PA_LATENCY ciclos despues,
// por eso NUM_CONJ == PA_LATENCY.
//
// Checkpoints (CKPT_STEP > 0): cada CKPT_STEP salidas validas de p2_act se
// promedian las ultimas NUM_CONJ (el ultimo estado de cada conjunto) y se
// entrega la estimacion sin detener el flujo. Es bit a bit igual al
// resultado final de una corrida de N + 5 muestras. CKPT_STEP = 0: solo el
// resultado final (fin_flujo_o = 1).
//
// Anchos:
//   N_WIDTH   el contador n4 llega a 5 + ceil(N_max / NUM_CONJ) (18 bits:
//             mas de 1 millon de muestras con NUM_CONJ = 9). Si desborda, la
//             estimacion se rompe sin aviso.
//   Q_FRAC    bits fraccionarios de q (Q_WIDTH = DATA_WIDTH + Q_FRAC). La
//             correccion de un marcador baja como ~2*NUM_CONJ*IQR/N; sin
//             bits fraccionarios se redondea a 0 y la estimacion se congela
//             en N ~ 4*NUM_CONJ*IQR*2^Q_FRAC. mediana_o / 2^Q_FRAC = valor.
// ============================================================================

module p2_fsm_top #(
    parameter integer DATA_WIDTH     = 32,
    parameter integer N_WIDTH        = 18,
    parameter integer SCALE_BITS     = 2,
    parameter integer NUM_STATES     = 6,
    parameter integer NP_WIDTH       = N_WIDTH + SCALE_BITS,
    parameter integer Q_FRAC         = 8,
    parameter integer Q_WIDTH        = DATA_WIDTH + Q_FRAC,  // no modificar
    parameter integer TERM_FRAC      = 8,                    // ver p2_mark_pipeline
    parameter integer ROM_DEPTH      = 1024,
    parameter integer ROM_ADDR_WIDTH = 10,
    parameter integer ROM_DATA_WIDTH = 12,
    parameter         ROM_INIT_FILE  = "recip_rom_init.mem",
    parameter integer MARKER_LATENCY = 6,                    // = LATENCY de p2_mark_pipeline
    parameter integer FIFO_DEPTH     = 32,                   // potencia de 2
    parameter integer FIFO_ADDR_WIDTH= 5,                    // log2(FIFO_DEPTH)
    parameter integer NUM_CONJ       = 9,                    // = PA_LATENCY
    parameter integer CKPT_STEP      = 0,                    // 0 o >= NUM_CONJ
    parameter integer CNT_WIDTH      = 20                    // ancho de n_muestras_o
)(
    input  wire                      clk,
    input  wire                      rst_n,

    input  wire                      valid_in,
    input  wire [DATA_WIDTH-1:0]     data_in,

    output reg                       valid_out,      // pulso: resultado nuevo
    output reg  [Q_WIDTH-1:0]        mediana_o,      // Q_FRAC bits fraccionarios
    output reg  [CNT_WIDTH-1:0]      n_muestras_o,   // N de la estimacion (sin las 5 iniciales)
    output reg                       fin_flujo_o     // 1: resultado final del flujo
);

    // p2_act (_r1, _r2) + marcador + registro de realimentacion pa_*_i
    localparam integer PA_LATENCY    = 3 + MARKER_LATENCY;
    localparam integer LANE_BITS     = 4;   // >= log2(NUM_CONJ)
    localparam integer FEED_CNT_BITS = 4;   // >= log2(NUM_CONJ + 1)
    localparam integer DRAIN_BITS    = 4;   // >= log2(PA_LATENCY + 1)

    // Chequeos en elaboracion: un modulo inexistente detiene la sintesis
    generate
        if (NUM_CONJ != PA_LATENCY) begin : g_chk_num_conj
            ERROR_NUM_CONJ_debe_ser_3_mas_MARKER_LATENCY u_error ();
        end
        if ((CKPT_STEP != 0) && (CKPT_STEP < NUM_CONJ)) begin : g_chk_ckpt
            ERROR_CKPT_STEP_debe_ser_0_o_mayor_igual_a_NUM_CONJ u_error ();
        end
        if (Q_WIDTH != DATA_WIDTH + Q_FRAC) begin : g_chk_q_width
            ERROR_Q_WIDTH_debe_ser_DATA_WIDTH_mas_Q_FRAC u_error ();
        end
    endgenerate

    // One-hot
    localparam [NUM_STATES-1:0]
        S_IDLE      = 6'd1,
        S_FIFO_INIT = 6'd2,
        S_MARK_INIT = 6'd4,
        S_MEDIAN    = 6'd8,
        S_FIFO_CLR  = 6'd16,
        S_MED_PROM  = 6'd32;

    reg [NUM_STATES-1:0] state, state_next;

    // ------------------------------------------------------------------
    // FIFO de entrada
    // ------------------------------------------------------------------
    wire                        fifo_wr_en;
    wire                        fifo_rd_en;
    wire [DATA_WIDTH-1:0]       fifo_dout;
    wire                        fifo_empty;
    wire                        fifo_par_rd_en;
    wire [5*DATA_WIDTH-1:0]     fifo_dout_par;
    wire                        fifo_par_valid;

    assign fifo_wr_en = valid_in && (state == S_IDLE       ||
                                      state == S_FIFO_INIT ||
                                      state == S_MARK_INIT ||
                                      state == S_MEDIAN);

    fifo_parallel_pop #(
        .WIDTH      (DATA_WIDTH),
        .DEPTH      (FIFO_DEPTH),
        .D          (5),
        .ADDR_WIDTH (FIFO_ADDR_WIDTH)
    ) u_fifo (
        .clk            (clk),
        .rst_n          (rst_n),
        .wr_en          (fifo_wr_en),
        .din            (data_in),
        .full           (),
        .rd_en          (fifo_rd_en),
        .dout           (fifo_dout),
        .empty          (fifo_empty),
        .par_rd_en      (fifo_par_rd_en),
        .dout_par_flat  (fifo_dout_par),
        .par_valid      (fifo_par_valid)
    );

    assign fifo_par_rd_en = (state == S_FIFO_INIT) && fifo_par_valid;

    // ------------------------------------------------------------------
    // mark_init (una vez por flujo). Las muestras pasan al formato de q.
    // ------------------------------------------------------------------
    wire                  mi_valid_in = fifo_par_rd_en;
    wire [Q_WIDTH-1:0]    mi_m0 = fifo_dout_par[0*DATA_WIDTH +: DATA_WIDTH] << Q_FRAC;
    wire [Q_WIDTH-1:0]    mi_m1 = fifo_dout_par[1*DATA_WIDTH +: DATA_WIDTH] << Q_FRAC;
    wire [Q_WIDTH-1:0]    mi_m2 = fifo_dout_par[2*DATA_WIDTH +: DATA_WIDTH] << Q_FRAC;
    wire [Q_WIDTH-1:0]    mi_m3 = fifo_dout_par[3*DATA_WIDTH +: DATA_WIDTH] << Q_FRAC;
    wire [Q_WIDTH-1:0]    mi_m4 = fifo_dout_par[4*DATA_WIDTH +: DATA_WIDTH] << Q_FRAC;

    wire                  mi_valid_out;
    wire [Q_WIDTH-1:0]    mi_q0_o,  mi_q1_o,  mi_q2_o,  mi_q3_o,  mi_q4_o;
    wire [N_WIDTH-1:0]    mi_n0_o,  mi_n1_o,  mi_n2_o,  mi_n3_o,  mi_n4_o;
    wire [NP_WIDTH-1:0]   mi_np0_o, mi_np1_o, mi_np2_o, mi_np3_o, mi_np4_o;

    mark_init #(
        .Q_WIDTH    (Q_WIDTH),
        .N_WIDTH    (N_WIDTH),
        .SCALE_BITS (SCALE_BITS),
        .NP_WIDTH   (NP_WIDTH)
    ) u_mark_init (
        .clk       (clk),
        .rst_n     (rst_n),
        .valid_in  (mi_valid_in),
        .m0_i      (mi_m0),
        .m1_i      (mi_m1),
        .m2_i      (mi_m2),
        .m3_i      (mi_m3),
        .m4_i      (mi_m4),
        .valid_out (mi_valid_out),
        .q0_o      (mi_q0_o),  .q1_o  (mi_q1_o),  .q2_o  (mi_q2_o),  .q3_o  (mi_q3_o),  .q4_o  (mi_q4_o),
        .n0_o      (mi_n0_o),  .n1_o  (mi_n1_o),  .n2_o  (mi_n2_o),  .n3_o  (mi_n3_o),  .n4_o  (mi_n4_o),
        .np0_o     (mi_np0_o), .np1_o (mi_np1_o), .np2_o (mi_np2_o), .np3_o (mi_np3_o), .np4_o (mi_np4_o)
    );

    reg        [Q_WIDTH-1:0]  init_q0,  init_q1,  init_q2,  init_q3,  init_q4;
    reg        [N_WIDTH-1:0]  init_n0,  init_n1,  init_n2,  init_n3,  init_n4;
    reg        [NP_WIDTH-1:0] init_np0, init_np1, init_np2, init_np3, init_np4;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            init_q0  <= {Q_WIDTH{1'b0}};
            init_q1  <= {Q_WIDTH{1'b0}};
            init_q2  <= {Q_WIDTH{1'b0}};
            init_q3  <= {Q_WIDTH{1'b0}};
            init_q4  <= {Q_WIDTH{1'b0}};
            init_n0  <= {N_WIDTH{1'b0}};
            init_n1  <= {N_WIDTH{1'b0}};
            init_n2  <= {N_WIDTH{1'b0}};
            init_n3  <= {N_WIDTH{1'b0}};
            init_n4  <= {N_WIDTH{1'b0}};
            init_np0 <= {NP_WIDTH{1'b0}};
            init_np1 <= {NP_WIDTH{1'b0}};
            init_np2 <= {NP_WIDTH{1'b0}};
            init_np3 <= {NP_WIDTH{1'b0}};
            init_np4 <= {NP_WIDTH{1'b0}};
        end else if (mi_valid_out) begin
            init_q0  <= mi_q0_o;
            init_q1  <= mi_q1_o;
            init_q2  <= mi_q2_o;
            init_q3  <= mi_q3_o;
            init_q4  <= mi_q4_o;
            init_n0  <= mi_n0_o; init_n1 <= mi_n1_o; init_n2 <= mi_n2_o; init_n3 <= mi_n3_o; init_n4 <= mi_n4_o;
            init_np0 <= mi_np0_o; init_np1 <= mi_np1_o; init_np2 <= mi_np2_o; init_np3 <= mi_np3_o; init_np4 <= mi_np4_o;
        end
    end

    // ------------------------------------------------------------------
    // p2_act
    // ------------------------------------------------------------------
    reg                        pa_valid_in;
    reg         [Q_WIDTH-1:0]  pa_x_i;
    reg         [Q_WIDTH-1:0]  pa_q0_i,  pa_q1_i,  pa_q2_i,  pa_q3_i,  pa_q4_i;
    reg         [N_WIDTH-1:0]  pa_n0_i,  pa_n1_i,  pa_n2_i,  pa_n3_i,  pa_n4_i;
    reg         [NP_WIDTH-1:0] pa_np0_i, pa_np1_i, pa_np2_i, pa_np3_i, pa_np4_i;

    wire                      pa_valid_out;
    wire        [Q_WIDTH-1:0] pa_q0_o,  pa_q1_o,  pa_q2_o,  pa_q3_o,  pa_q4_o;
    wire        [N_WIDTH-1:0] pa_n0_o,  pa_n1_o,  pa_n2_o,  pa_n3_o,  pa_n4_o;
    wire        [NP_WIDTH-1:0] pa_np0_o, pa_np1_o, pa_np2_o, pa_np3_o, pa_np4_o;

    p2_act #(
        .N_WIDTH        (N_WIDTH),
        .SCALE_BITS     (SCALE_BITS),
        .NP_WIDTH       (NP_WIDTH),
        .Q_WIDTH        (Q_WIDTH),
        .ROM_DEPTH      (ROM_DEPTH),
        .ROM_ADDR_WIDTH (ROM_ADDR_WIDTH),
        .ROM_DATA_WIDTH (ROM_DATA_WIDTH),
        .ROM_INIT_FILE  (ROM_INIT_FILE),
        .MARKER_LATENCY (MARKER_LATENCY),
        .TERM_FRAC      (TERM_FRAC)
    ) u_p2_act (
        .clk       (clk),
        .rst_n     (rst_n),
        .valid_in  (pa_valid_in),
        .x_i       (pa_x_i),
        .q0_i (pa_q0_i), .q1_i (pa_q1_i), .q2_i (pa_q2_i), .q3_i (pa_q3_i), .q4_i (pa_q4_i),
        .n0_i (pa_n0_i), .n1_i (pa_n1_i), .n2_i (pa_n2_i), .n3_i (pa_n3_i), .n4_i (pa_n4_i),
        .np0_i (pa_np0_i), .np1_i (pa_np1_i), .np2_i (pa_np2_i), .np3_i (pa_np3_i), .np4_i (pa_np4_i),
        .valid_out (pa_valid_out),
        .q0_o (pa_q0_o), .q1_o (pa_q1_o), .q2_o (pa_q2_o), .q3_o (pa_q3_o), .q4_o (pa_q4_o),
        .n0_o (pa_n0_o), .n1_o (pa_n1_o), .n2_o (pa_n2_o), .n3_o (pa_n3_o), .n4_o (pa_n4_o),
        .np0_o (pa_np0_o), .np1_o (pa_np1_o), .np2_o (pa_np2_o), .np3_o (pa_np3_o), .np4_o (pa_np4_o)
    );

    // ------------------------------------------------------------------
    // Alimentacion: un dato de la FIFO por ciclo en S_MEDIAN y S_FIFO_CLR
    // ------------------------------------------------------------------
    reg [FEED_CNT_BITS-1:0] feed_count;   // satura en NUM_CONJ

    wire feeding_state = (state == S_MEDIAN) || (state == S_FIFO_CLR);
    wire do_feed       = feeding_state && !fifo_empty;
    wire in_broadcast  = (feed_count < NUM_CONJ);

    assign fifo_rd_en = do_feed;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            pa_valid_in <= 1'b0;
            pa_x_i      <= {Q_WIDTH{1'b0}};
            pa_q0_i     <= {Q_WIDTH{1'b0}};
            pa_q1_i     <= {Q_WIDTH{1'b0}};
            pa_q2_i     <= {Q_WIDTH{1'b0}};
            pa_q3_i     <= {Q_WIDTH{1'b0}};
            pa_q4_i     <= {Q_WIDTH{1'b0}};
            pa_n0_i     <= {N_WIDTH{1'b0}};
            pa_n1_i     <= {N_WIDTH{1'b0}};
            pa_n2_i     <= {N_WIDTH{1'b0}};
            pa_n3_i     <= {N_WIDTH{1'b0}};
            pa_n4_i     <= {N_WIDTH{1'b0}};
            pa_np0_i    <= {NP_WIDTH{1'b0}};
            pa_np1_i    <= {NP_WIDTH{1'b0}};
            pa_np2_i    <= {NP_WIDTH{1'b0}};
            pa_np3_i    <= {NP_WIDTH{1'b0}};
            pa_np4_i    <= {NP_WIDTH{1'b0}};
        end else begin
            pa_valid_in <= do_feed;
            pa_x_i      <= fifo_dout << Q_FRAC;
            if (in_broadcast) begin
                pa_q0_i  <= init_q0;  pa_q1_i  <= init_q1;  pa_q2_i  <= init_q2;  pa_q3_i  <= init_q3;  pa_q4_i  <= init_q4;
                pa_n0_i  <= init_n0;  pa_n1_i  <= init_n1;  pa_n2_i  <= init_n2;  pa_n3_i  <= init_n3;  pa_n4_i  <= init_n4;
                pa_np0_i <= init_np0; pa_np1_i <= init_np1; pa_np2_i <= init_np2; pa_np3_i <= init_np3; pa_np4_i <= init_np4;
            end else begin
                pa_q0_i  <= pa_q0_o;  pa_q1_i  <= pa_q1_o;  pa_q2_i  <= pa_q2_o;
                pa_q3_i  <= pa_q3_o;  pa_q4_i  <= pa_q4_o;
                pa_n0_i  <= pa_n0_o;  pa_n1_i  <= pa_n1_o;  pa_n2_i  <= pa_n2_o;
                pa_n3_i  <= pa_n3_o;  pa_n4_i  <= pa_n4_o;
                pa_np0_i <= pa_np0_o; pa_np1_i <= pa_np1_o; pa_np2_i <= pa_np2_o;
                pa_np3_i <= pa_np3_o; pa_np4_i <= pa_np4_o;
            end
        end
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            feed_count   <= {FEED_CNT_BITS{1'b0}};
        end else if (state == S_IDLE) begin
            feed_count   <= {FEED_CNT_BITS{1'b0}};
        end else if (do_feed) begin
            if (feed_count < NUM_CONJ)
                feed_count <= feed_count + 1'b1;
        end
    end

    // ------------------------------------------------------------------
    // Resultado final: con la FIFO vacia en S_FIFO_CLR se suman las
    // PA_LATENCY salidas siguientes (un marcador central por conjunto)
    // ------------------------------------------------------------------
    reg         [DRAIN_BITS-1:0]        drain_count;
    reg         [Q_WIDTH+LANE_BITS-1:0] suma_medianas;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            suma_medianas   <= {(Q_WIDTH+LANE_BITS){1'b0}};
            drain_count     <= {DRAIN_BITS{1'b0}};
        end else if (state != S_FIFO_CLR || !fifo_empty) begin
            suma_medianas   <= {(Q_WIDTH+LANE_BITS){1'b0}};
            drain_count     <= {DRAIN_BITS{1'b0}};
        end else if (drain_count < PA_LATENCY) begin
            drain_count     <= drain_count + 1'b1;
            suma_medianas   <= suma_medianas + pa_q2_o;
        end
    end

    wire drain_finished = (state == S_FIFO_CLR) && fifo_empty && (drain_count == PA_LATENCY);

    // ------------------------------------------------------------------
    // Division por NUM_CONJ: suma / NUM_CONJ = (suma * DIV_M) >> DIV_S, con
    // DIV_M = ceil(2^DIV_S / NUM_CONJ). Con err = DIV_M*NUM_CONJ - 2^DIV_S,
    // el truncado es exacto si suma*err < 2^DIV_S para toda suma de
    // SUM_WIDTH bits; f_div_shift busca el menor DIV_S que lo cumple.
    // ------------------------------------------------------------------
    localparam integer SUM_WIDTH = Q_WIDTH + LANE_BITS;

    // Busca DIV_S en [w, w+16] (divisores de hasta 16 bits; w + 16 < 64)
    function integer f_div_shift;
        input integer d;
        input integer w;
        integer    s;
        reg [63:0] p2s, m, err;
        begin
            f_div_shift = w + 16;
            for (s = w + 16; s >= w; s = s - 1) begin
                p2s = 64'd1 << s;
                m   = (p2s + d - 1) / d;
                err = m * d - p2s;
                if ((((64'd1 << w) - 1) * err) < p2s)
                    f_div_shift = s;
            end
        end
    endfunction

    localparam integer     DIV_S = f_div_shift(NUM_CONJ, SUM_WIDTH);
    localparam [DIV_S:0]   DIV_M = ({1'b1, {DIV_S{1'b0}}} + NUM_CONJ - 1) / NUM_CONJ;

    // ------------------------------------------------------------------
    // Checkpoints: la salida f de p2_act es el conjunto f mod NUM_CONJ tras
    // la muestra f. Para N multiplo de CKPT_STEP se suman las salidas
    // N-NUM_CONJ .. N-1 (ckpt_fase en [CKPT_STEP-NUM_CONJ, CKPT_STEP-1]).
    // ------------------------------------------------------------------
    localparam integer CKPT_ULT = (CKPT_STEP > 0) ? CKPT_STEP - 1        : 0;
    localparam integer CKPT_INI = (CKPT_STEP > 0) ? CKPT_STEP - NUM_CONJ : 0;

    reg [CNT_WIDTH-1:0] out_count;    // salidas validas de p2_act en el flujo
    reg [CNT_WIDTH-1:0] ckpt_fase;    // out_count mod CKPT_STEP
    reg [SUM_WIDTH-1:0] ckpt_acc;
    reg [SUM_WIDTH-1:0] ckpt_suma;
    reg [CNT_WIDTH-1:0] ckpt_n;
    reg                 ckpt_listo;   // 1 ciclo: ckpt_suma/ckpt_n cargados

    wire ckpt_ultima  = (ckpt_fase == CKPT_ULT);
    wire ckpt_ventana = (ckpt_fase >= CKPT_INI);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            out_count  <= {CNT_WIDTH{1'b0}};
            ckpt_fase  <= {CNT_WIDTH{1'b0}};
            ckpt_acc   <= {SUM_WIDTH{1'b0}};
            ckpt_suma  <= {SUM_WIDTH{1'b0}};
            ckpt_n     <= {CNT_WIDTH{1'b0}};
            ckpt_listo <= 1'b0;
        end else if (state == S_IDLE) begin
            out_count  <= {CNT_WIDTH{1'b0}};
            ckpt_fase  <= {CNT_WIDTH{1'b0}};
            ckpt_acc   <= {SUM_WIDTH{1'b0}};
            ckpt_listo <= 1'b0;
        end else begin
            ckpt_listo <= 1'b0;
            if (pa_valid_out) begin
                out_count <= out_count + 1'b1;
                if (CKPT_STEP > 0) begin
                    if (ckpt_ultima) begin
                        ckpt_fase  <= {CNT_WIDTH{1'b0}};
                        ckpt_acc   <= {SUM_WIDTH{1'b0}};
                        ckpt_suma  <= ckpt_acc + pa_q2_o;
                        ckpt_n     <= out_count + 1'b1;
                        ckpt_listo <= 1'b1;
                    end else begin
                        ckpt_fase  <= ckpt_fase + 1'b1;
                        if (ckpt_ventana)
                            ckpt_acc <= ckpt_acc + pa_q2_o;
                    end
                end
            end
        end
    end

    // Divisor compartido: un checkpoint y el resultado final nunca coinciden.
    // use_dsp = "no": en LUTs (quitarlo si no cierra timing).
    wire [SUM_WIDTH-1:0] div_entrada = ckpt_listo ? ckpt_suma : suma_medianas;

    (* use_dsp = "no" *)
    wire [SUM_WIDTH+DIV_S:0] media_prod = div_entrada * DIV_M;

    // ------------------------------------------------------------------
    // Transicion de estados
    // ------------------------------------------------------------------
    always @* begin
        state_next = state;
        case (state)
            S_IDLE:      if (valid_in) state_next = S_FIFO_INIT;
            S_FIFO_INIT: if (fifo_par_valid) state_next = S_MARK_INIT;
            S_MARK_INIT: if (mi_valid_out) state_next = S_MEDIAN;
            S_MEDIAN:    if (!valid_in) state_next = S_FIFO_CLR;
            S_FIFO_CLR:  if (drain_finished) state_next = S_MED_PROM;
            S_MED_PROM:  state_next = S_IDLE;
            default:     state_next = S_IDLE;
        endcase
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) state <= S_IDLE;
        else        state <= state_next;
    end

    // ------------------------------------------------------------------
    // Salida
    // ------------------------------------------------------------------
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            valid_out    <= 1'b0;
            mediana_o    <= {Q_WIDTH{1'b0}};
            n_muestras_o <= {CNT_WIDTH{1'b0}};
            fin_flujo_o  <= 1'b0;
        end else if (ckpt_listo) begin
            valid_out    <= 1'b1;
            mediana_o    <= media_prod[DIV_S +: Q_WIDTH];
            n_muestras_o <= ckpt_n;
            fin_flujo_o  <= 1'b0;
        end else if (state == S_MED_PROM) begin
            valid_out    <= 1'b1;
            mediana_o    <= media_prod[DIV_S +: Q_WIDTH];
            n_muestras_o <= out_count;
            fin_flujo_o  <= 1'b1;
        end else begin
            valid_out    <= 1'b0;
            fin_flujo_o  <= 1'b0;
        end
    end

endmodule
