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
// p2_mark_pipeline.v -- Actualizacion de un marcador interno (i = 1, 2, 3) del
// P^2 con la formula parabolica (y la lineal si falla la monotonicidad).
// Pipeline de LATENCY = 6 etapas, II = 1.
//
// Formatos: n, np y q sin signo. Las diferencias de q entre vecinos van con
// signo y un bit extra (Q_SIG_WIDTH): con la actualizacion en paralelo dos
// marcadores pueden cruzarse transitoriamente. dd (+1, -1, 0) es el unico
// valor con signo de la parte entera; toda mezcla con dd usa $signed().
//
// Division por reciproco normalizado: D = m * 2^e con m en [1, 2), entonces
//     X / D = X * (1/m) * 2^-e
// La ROM (recip_rom) guarda 1/m; su direccion son los ROM_ADDR_WIDTH bits bajo
// el primer 1 de D (contador de ceros + desplazador). El 2^-e se aplica con un
// corrimiento con redondeo despues de multiplicar. La direccion 0 (D = 2^e)
// guarda 0.5 y se desplaza un bit menos, asi 1/2^e es exacto. Hasta
// ROM_ADDR_WIDTH+1 bits significativos la mantisa es exacta; por encima el
// error relativo es <= 2^-ROM_ADDR_WIDTH.
//
// Etapas:
//   dec  (comb.)  d = np - n, decide dd
//   _s1 -> _s2    denominadores, normalizacion (direcciones y e) y factores
//   _s2 -> _s3    lectura de ROM; termMon reutiliza el dato de term1 o term2
//   _s3 -> _s4    productos completos (absorbibles en el registro M/P del DSP48)
//   _s4 -> _s5    desnormalizacion: corrimiento variable con redondeo
//   _s5 -> _s6    q_nuevo = qi + term3*(term1+term2)
//   salida        monotonicidad: parabolica o lineal
// Si el marcador no se mueve, q_i/n_i pasan por una cadena de LATENCY
// registros. Todo lo que depende de move se fija en 0 cuando move = 0 para
// evitar conmutacion innecesaria.
// ============================================================================

module p2_mark_pipeline #(
    parameter integer N_WIDTH        = 10,
    parameter integer SCALE_BITS     = 2,    // np en unidades de 2^-SCALE_BITS
    parameter integer Q_WIDTH        = 16,
    parameter integer ROM_DEPTH      = 1024, // = 2^ROM_ADDR_WIDTH
    parameter integer ROM_ADDR_WIDTH = 10,
    parameter integer ROM_DATA_WIDTH = 12,   // todos los bits fraccionarios
    parameter         ROM_INIT_FILE  = "recip_rom_init.mem",
    parameter integer LATENCY        = 6,    // registros _s1.._s6
    parameter integer TERM_FRAC      = 8     // bits fraccionarios de term1/term2 (0..ROM_DATA_WIDTH-3)
)(
    input  wire                                     clk,
    input  wire                                     rst_n,

    input  wire                                     valid_in,
    input  wire        [N_WIDTH+SCALE_BITS-1:0]     np_i,

    input  wire        [N_WIDTH-1:0]                n_im1,
    input  wire        [N_WIDTH-1:0]                n_i,
    input  wire        [N_WIDTH-1:0]                n_ip1,

    input  wire        [Q_WIDTH-1:0]                q_im1,
    input  wire        [Q_WIDTH-1:0]                q_i,
    input  wire        [Q_WIDTH-1:0]                q_ip1,

    output wire                                     valid_out,
    output wire        [Q_WIDTH-1:0]                q_out,
    output wire        [N_WIDTH-1:0]                n_out
);

    localparam integer NP_WIDTH_INT         = N_WIDTH + SCALE_BITS;
    localparam integer DD_WIDTH             = SCALE_BITS + 1;
    localparam integer Q_SIG_WIDTH          = Q_WIDTH + 1;
    localparam integer TERM01_WIDTH         = N_WIDTH;                         // denom +- dd
    localparam integer NQ_PROD_WIDTH        = TERM01_WIDTH + Q_SIG_WIDTH;      // termX_1_0
    localparam integer NQ_ROM_PROD_WIDTH    = NQ_PROD_WIDTH + ROM_DATA_WIDTH;  // termX_1_0 * rom
    localparam integer SUM23_WIDTH          = NQ_PROD_WIDTH + 1;               // term1 + term2
    localparam integer ROM_SIGNED_WIDTH     = ROM_DATA_WIDTH + 1;              // +-dato de ROM
    localparam integer MON_PROD_WIDTH       = Q_WIDTH + ROM_SIGNED_WIDTH;
    localparam integer TERM3_SUM_PROD_WIDTH = ROM_SIGNED_WIDTH + SUM23_WIDTH;

    // Normalizacion: los tres denominadores con el ancho de denom3
    localparam integer DEN_WIDTH            = N_WIDTH + 1;
    localparam integer EXP_WIDTH            = $clog2(DEN_WIDTH);  // e
    localparam integer SH_WIDTH             = EXP_WIDTH + 2;      // suma de dos k = e + (addr != 0)

    localparam signed [NP_WIDTH_INT:0] ONE_SCALED = (1 <<< SCALE_BITS);

    // TERM_FRAC: term1/term2 llevan adelantado el factor 2^-(k3-1) de 1/denom3;
    // sin bits fraccionarios se anulan para N grande y el marcador se congela.
    generate
        if ((TERM_FRAC < 0) || (TERM_FRAC > ROM_DATA_WIDTH - 3) || (N_WIDTH <= TERM_FRAC + 1)) begin : g_chk_term_frac
            ERROR_TERM_FRAC_fuera_de_rango u_error ();
        end
    endgenerate

    // Ceros a la izquierda (den = 0 solo con move = 0)
    function automatic [EXP_WIDTH-1:0] f_lzc;
        input [DEN_WIDTH-1:0] den;
        integer b;
        begin
            f_lzc = DEN_WIDTH - 1;
            for (b = 0; b < DEN_WIDTH; b = b + 1)
                if (den[b]) f_lzc = DEN_WIDTH - 1 - b;
        end
    endfunction

    // Direccion de ROM: los ROM_ADDR_WIDTH bits que siguen al primer 1
    function automatic [ROM_ADDR_WIDTH-1:0] f_norm_addr;
        input [DEN_WIDTH-1:0] den;
        input [EXP_WIDTH-1:0] lz;
        reg   [DEN_WIDTH+ROM_ADDR_WIDTH-1:0] den_norm;
        begin
            den_norm    = {den, {ROM_ADDR_WIDTH{1'b0}}} << lz;
            f_norm_addr = den_norm[DEN_WIDTH+ROM_ADDR_WIDTH-2 : DEN_WIDTH-1];
        end
    endfunction

    // ------------------------------------------------------------------
    // Decision: |np - n| >= 1 y hueco con el vecino > 1
    // ------------------------------------------------------------------
    wire        [NP_WIDTH_INT-1:0] n_i_scaled = n_i << SCALE_BITS;
    wire signed [NP_WIDTH_INT:0] d_dec = $signed({1'b0, np_i}) - $signed({1'b0, n_i_scaled});

    wire        [N_WIDTH-1:0]    gap_hi_dec    = n_ip1 - n_i;
    wire        [N_WIDTH-1:0]    gap_lo_hi_dec = n_i - n_im1;

    wire dd_pos_dec = (d_dec >= ONE_SCALED)  && (gap_hi_dec    > {{(N_WIDTH-1){1'b0}},1'b1});
    wire dd_neg_dec = (d_dec <= -ONE_SCALED) && (gap_lo_hi_dec > {{(N_WIDTH-1){1'b0}},1'b1});
    wire move_dec   = dd_pos_dec || dd_neg_dec;
    wire signed [DD_WIDTH-1:0] dd_dec =
        dd_pos_dec ? {{(DD_WIDTH-1){1'b0}},1'b1} : (dd_neg_dec ? {(DD_WIDTH){1'b1}} : {N_WIDTH{1'b0}});

    // ------------------------------------------------------------------
    // _s1
    // ------------------------------------------------------------------
    reg                       valid_s1, move_s1;
    reg  signed [DD_WIDTH-1:0] dd_s1;
    reg         [N_WIDTH-1:0] nim1_s1, ni_s1, nip1_s1;
    reg         [Q_WIDTH-1:0] qim1_s1, qi_s1, qip1_s1;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            valid_s1 <= 1'b0;
            move_s1  <= 1'b0;
            dd_s1    <= {DD_WIDTH{1'b0}};
            nim1_s1  <= {N_WIDTH{1'b0}};
            ni_s1    <= {N_WIDTH{1'b0}};
            nip1_s1  <= {N_WIDTH{1'b0}};
            qim1_s1  <= {Q_WIDTH{1'b0}};
            qi_s1    <= {Q_WIDTH{1'b0}};
            qip1_s1  <= {Q_WIDTH{1'b0}};
        end else begin
            valid_s1 <= valid_in;
            move_s1  <= move_dec;
            dd_s1    <= dd_dec;
            nim1_s1  <= n_im1;
            ni_s1    <= n_i;
            nip1_s1  <= n_ip1;
            qim1_s1  <= q_im1;
            qi_s1    <= q_i;
            qip1_s1  <= q_ip1;
        end
    end

    // ------------------------------------------------------------------
    // _s1 -> _s2: denominadores (>= 1 por el orden de los marcadores),
    // normalizacion y factores que no dependen de la ROM
    // ------------------------------------------------------------------
    wire [N_WIDTH-1:0] denom1_real = nip1_s1 - ni_s1;
    wire [N_WIDTH-1:0] denom2_real = ni_s1   - nim1_s1;
    wire [N_WIDTH:0]   denom3_real = nip1_s1 - nim1_s1;

    wire [DEN_WIDTH-1:0] den1_w = {1'b0, denom1_real};
    wire [DEN_WIDTH-1:0] den2_w = {1'b0, denom2_real};
    wire [DEN_WIDTH-1:0] den3_w = denom3_real;

    wire [EXP_WIDTH-1:0] lz1_w = f_lzc(den1_w);
    wire [EXP_WIDTH-1:0] lz2_w = f_lzc(den2_w);
    wire [EXP_WIDTH-1:0] lz3_w = f_lzc(den3_w);

    wire [ROM_ADDR_WIDTH-1:0] addr1_w = move_s1 ? f_norm_addr(den1_w, lz1_w) : {ROM_ADDR_WIDTH{1'b0}};
    wire [ROM_ADDR_WIDTH-1:0] addr2_w = move_s1 ? f_norm_addr(den2_w, lz2_w) : {ROM_ADDR_WIDTH{1'b0}};
    wire [ROM_ADDR_WIDTH-1:0] addr3_w = move_s1 ? f_norm_addr(den3_w, lz3_w) : {ROM_ADDR_WIDTH{1'b0}};

    wire [EXP_WIDTH-1:0] e1_w = move_s1 ? (DEN_WIDTH - 1 - lz1_w) : {EXP_WIDTH{1'b0}};
    wire [EXP_WIDTH-1:0] e2_w = move_s1 ? (DEN_WIDTH - 1 - lz2_w) : {EXP_WIDTH{1'b0}};
    wire [EXP_WIDTH-1:0] e3_w = move_s1 ? (DEN_WIDTH - 1 - lz3_w) : {EXP_WIDTH{1'b0}};

    // Ambas ramas con $signed() para no perder el signo de dd
    wire [TERM01_WIDTH-1:0] term1_0_1_w =
        move_s1 ? ($signed({1'b0, denom2_real}) + {{(TERM01_WIDTH-DD_WIDTH){dd_s1[2]}}, dd_s1}) : $signed({TERM01_WIDTH{1'b0}});
    wire [TERM01_WIDTH-1:0] term2_0_1_w =
        move_s1 ? ($signed({1'b0, denom1_real}) - {{(TERM01_WIDTH-DD_WIDTH){dd_s1[2]}}, dd_s1}) : $signed({TERM01_WIDTH{1'b0}});

    wire signed [Q_SIG_WIDTH-1:0]   term1_0_2_w   = move_s1 ? ($signed({1'b0, qip1_s1}) - $signed({1'b0, qi_s1}))   : $signed({Q_SIG_WIDTH{1'b0}});
    wire signed [Q_SIG_WIDTH-1:0]   term2_0_2_w   = move_s1 ? ($signed({1'b0, qi_s1})   - $signed({1'b0, qim1_s1})) : $signed({Q_SIG_WIDTH{1'b0}});

    // ------------------------------------------------------------------
    // _s2
    // ------------------------------------------------------------------
    reg                             valid_s2, move_s2;
    reg  signed [DD_WIDTH-1:0]      dd_s2;
    reg         [ROM_ADDR_WIDTH-1:0]addr1_s2, addr2_s2, addr3_s2;
    reg         [EXP_WIDTH-1:0]     e1_s2, e2_s2, e3_s2;
    reg  signed [TERM01_WIDTH-1:0]  term1_0_1_s2, term2_0_1_s2;
    reg  signed [Q_SIG_WIDTH-1:0]   term1_0_2_s2, term2_0_2_s2;
    reg  signed [Q_WIDTH-1:0]       qim1_s2, qi_s2, qip1_s2;
    reg         [N_WIDTH-1:0]       ni_s2;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            valid_s2       <= 1'b0;
            move_s2        <= 1'b0;
            dd_s2          <= {DD_WIDTH{1'b0}};
            addr1_s2       <= {ROM_ADDR_WIDTH{1'b0}};
            addr2_s2       <= {ROM_ADDR_WIDTH{1'b0}};
            addr3_s2       <= {ROM_ADDR_WIDTH{1'b0}};
            e1_s2          <= {EXP_WIDTH{1'b0}};
            e2_s2          <= {EXP_WIDTH{1'b0}};
            e3_s2          <= {EXP_WIDTH{1'b0}};
            term1_0_1_s2   <= {TERM01_WIDTH{1'b0}};
            term2_0_1_s2   <= {TERM01_WIDTH{1'b0}};
            term1_0_2_s2   <= {Q_SIG_WIDTH{1'b0}};
            term2_0_2_s2   <= {Q_SIG_WIDTH{1'b0}};
            qim1_s2        <= {Q_WIDTH{1'b0}};
            qi_s2          <= {Q_WIDTH{1'b0}};
            qip1_s2        <= {Q_WIDTH{1'b0}};
            ni_s2          <= {N_WIDTH{1'b0}};
        end else begin
            valid_s2       <= valid_s1;
            move_s2        <= move_s1;
            dd_s2          <= dd_s1;
            addr1_s2       <= addr1_w;
            addr2_s2       <= addr2_w;
            addr3_s2       <= addr3_w;
            e1_s2          <= e1_w;
            e2_s2          <= e2_w;
            e3_s2          <= e3_w;
            term1_0_1_s2   <= term1_0_1_w;
            term1_0_2_s2   <= term1_0_2_w;
            term2_0_1_s2   <= term2_0_1_w;
            term2_0_2_s2   <= term2_0_2_w;
            qim1_s2        <= qim1_s1;
            qi_s2          <= qi_s1;
            qip1_s2        <= qip1_s1;
            ni_s2          <= ni_s1;
        end
    end

    // ------------------------------------------------------------------
    // ROMs: rom_a da 1/denom1 y 1/denom2, rom_b 1/denom3 (su puerto B no
    // se usa: termMon reutiliza rom1_s3 o rom2_s3). Dato valido en _s3.
    // ------------------------------------------------------------------
    wire [ROM_DATA_WIDTH-1:0] rom1_s3, rom2_s3, rom3_s3;

    recip_rom #(
        .DEPTH      (ROM_DEPTH),
        .DATA_WIDTH (ROM_DATA_WIDTH),
        .ADDR_WIDTH (ROM_ADDR_WIDTH),
        .INIT_FILE  (ROM_INIT_FILE)
    ) rom_a (
        .clk    (clk),
        .addr_a (addr1_s2),
        .dout_a (rom1_s3),
        .addr_b (addr2_s2),
        .dout_b (rom2_s3)
    );

    recip_rom #(
        .DEPTH      (ROM_DEPTH),
        .DATA_WIDTH (ROM_DATA_WIDTH),
        .ADDR_WIDTH (ROM_ADDR_WIDTH),
        .INIT_FILE  (ROM_INIT_FILE)
    ) rom_b (
        .clk    (clk),
        .addr_a (addr3_s2),
        .dout_a (rom3_s3),
        .addr_b ({ROM_ADDR_WIDTH{1'b0}}),
        .dout_b ()
    );

    // ------------------------------------------------------------------
    // _s2 -> _s3
    // ------------------------------------------------------------------
    wire signed [NQ_PROD_WIDTH-1:0] term1_1_0_w = term1_0_1_s2 * term1_0_2_s2;
    wire signed [NQ_PROD_WIDTH-1:0] term2_1_0_w = term2_0_1_s2 * term2_0_2_s2;

    // Magnitud de termMon; el signo lo aporta recip4_signed_w
    wire signed [Q_SIG_WIDTH-1:0] termMon_1_0_w = (dd_s2 < 0) ? term2_0_2_s2 : term1_0_2_s2;

    // Corrimientos de desnormalizacion, con k = e + (addr != 0):
    //   1/denom = rom / 2^(ROM_DATA_WIDTH-1 + k)
    // term1 y term2 adelantan el factor 2^-(k3-1) de 1/denom3 (k3 >= 1 con
    // move = 1), asi el producto final por rom3 tiene corrimiento fijo.
    // termMon usa k2 si dd < 0 y k1 si no.
    wire                 nz1_w = |addr1_s2;
    wire                 nz2_w = |addr2_s2;
    wire                 nz3_w = |addr3_s2;
    wire [EXP_WIDTH:0]   k1_w  = e1_s2 + nz1_w;
    wire [EXP_WIDTH:0]   k2_w  = e2_s2 + nz2_w;
    wire [EXP_WIDTH:0]   k3_w  = e3_s2 + nz3_w;
    wire [SH_WIDTH-1:0]  sh1_w = k1_w + k3_w;
    wire [SH_WIDTH-1:0]  sh2_w = k2_w + k3_w;
    wire [EXP_WIDTH:0]   shm_w = (dd_s2 < 0) ? k2_w : k1_w;

    // ------------------------------------------------------------------
    // _s3 (alineado con la salida de la ROM)
    // ------------------------------------------------------------------
    reg                                     valid_s3, move_s3;
    reg  signed [DD_WIDTH-1:0]              dd_s3;
    reg  signed [NQ_PROD_WIDTH-1:0]         term1_1_0_s3, term2_1_0_s3;
    reg  signed [Q_SIG_WIDTH-1:0]           termMon_1_0_s3;
    reg         [SH_WIDTH-1:0]              sh1_s3, sh2_s3;
    reg         [EXP_WIDTH:0]               shm_s3;
    reg         [Q_WIDTH-1:0]               qim1_s3, qi_s3, qip1_s3;
    reg         [N_WIDTH-1:0]               ni_s3;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            valid_s3       <= 1'b0;
            move_s3        <= 1'b0;
            dd_s3          <= {DD_WIDTH{1'b0}};
            term1_1_0_s3   <= {NQ_PROD_WIDTH{1'b0}};
            term2_1_0_s3   <= {NQ_PROD_WIDTH{1'b0}};
            termMon_1_0_s3 <= {Q_SIG_WIDTH{1'b0}};
            sh1_s3         <= {SH_WIDTH{1'b0}};
            sh2_s3         <= {SH_WIDTH{1'b0}};
            shm_s3         <= {(EXP_WIDTH+1){1'b0}};
            qim1_s3        <= {Q_WIDTH{1'b0}};
            qi_s3          <= {Q_WIDTH{1'b0}};
            qip1_s3        <= {Q_WIDTH{1'b0}};
            ni_s3          <= {N_WIDTH{1'b0}};
        end else begin
            valid_s3       <= valid_s2;
            move_s3        <= move_s2;
            dd_s3          <= dd_s2;
            term1_1_0_s3   <= term1_1_0_w;
            term2_1_0_s3   <= term2_1_0_w;
            termMon_1_0_s3 <= termMon_1_0_w;
            sh1_s3         <= sh1_w;
            sh2_s3         <= sh2_w;
            shm_s3         <= shm_w;
            qim1_s3        <= qim1_s2;
            qi_s3          <= qi_s2;
            qip1_s3        <= qip1_s2;
            ni_s3          <= ni_s2;
        end
    end

    // ------------------------------------------------------------------
    // _s3 -> _s4: productos por el reciproco, sin redondeo
    // ------------------------------------------------------------------
    wire signed [NQ_ROM_PROD_WIDTH-1:0] term1_2_0_full = term1_1_0_s3 * $signed({1'b0, rom1_s3});
    wire signed [NQ_ROM_PROD_WIDTH-1:0] term2_2_0_full = term2_1_0_s3 * $signed({1'b0, rom2_s3});

    // term3 = dd * rom3, en el formato de la ROM (se renormaliza al final)
    wire signed [ROM_SIGNED_WIDTH-1:0] term3_2_0_w =
        (dd_s3 < 0) ? -$signed({1'b0, rom3_s3}) : $signed({1'b0, rom3_s3});

    // 1/(n[i+dd] - n[i]): el denominador de termMon es denom1 (dd > 0) o
    // -denom2 (dd < 0)
    wire signed [ROM_SIGNED_WIDTH-1:0] recip4_signed_w =
        (dd_s3 < 0) ? -$signed({1'b0, rom2_s3}) : $signed({1'b0, rom1_s3});
    wire signed [MON_PROD_WIDTH-1:0] termMon_2_0_full = termMon_1_0_s3 * recip4_signed_w;

    // ------------------------------------------------------------------
    // _s4
    // ------------------------------------------------------------------
    reg                                  valid_s4, move_s4;
    reg  signed [DD_WIDTH-1:0]           dd_s4;
    reg  signed [NQ_ROM_PROD_WIDTH-1:0]  term1_2_0_full_s4, term2_2_0_full_s4;
    reg  signed [MON_PROD_WIDTH-1:0]     termMon_2_0_full_s4;
    reg  signed [ROM_SIGNED_WIDTH-1:0]   term3_2_0_s4;
    reg         [SH_WIDTH-1:0]           sh1_s4, sh2_s4;
    reg         [EXP_WIDTH:0]            shm_s4;
    reg         [Q_WIDTH-1:0]            qim1_s4, qi_s4, qip1_s4;
    reg         [N_WIDTH-1:0]            ni_s4;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            valid_s4            <= 1'b0;
            move_s4             <= 1'b0;
            dd_s4               <= {DD_WIDTH{1'b0}};
            term1_2_0_full_s4   <= {NQ_ROM_PROD_WIDTH{1'b0}};
            term2_2_0_full_s4   <= {NQ_ROM_PROD_WIDTH{1'b0}};
            termMon_2_0_full_s4 <= {MON_PROD_WIDTH{1'b0}};
            term3_2_0_s4        <= {ROM_SIGNED_WIDTH{1'b0}};
            sh1_s4              <= {SH_WIDTH{1'b0}};
            sh2_s4              <= {SH_WIDTH{1'b0}};
            shm_s4              <= {(EXP_WIDTH+1){1'b0}};
            qim1_s4             <= {Q_WIDTH{1'b0}};
            qi_s4               <= {Q_WIDTH{1'b0}};
            qip1_s4             <= {Q_WIDTH{1'b0}};
            ni_s4               <= {N_WIDTH{1'b0}};
        end else begin
            valid_s4            <= valid_s3;
            move_s4             <= move_s3;
            dd_s4               <= dd_s3;
            term1_2_0_full_s4   <= term1_2_0_full;
            term2_2_0_full_s4   <= term2_2_0_full;
            termMon_2_0_full_s4 <= termMon_2_0_full;
            term3_2_0_s4        <= term3_2_0_w;
            sh1_s4              <= sh1_s3;
            sh2_s4              <= sh2_s3;
            shm_s4              <= shm_s3;
            qim1_s4             <= qim1_s3;
            qi_s4               <= qi_s3;
            qip1_s4             <= qip1_s3;
            ni_s4               <= ni_s3;
        end
    end

    // ------------------------------------------------------------------
    // _s4 -> _s5: desnormalizacion, round(x / 2^T) = ((x >> (T-1)) + 1) >> 1
    //   term1/term2: T = ROM_DATA_WIDTH-2-TERM_FRAC + sh (quedan con TERM_FRAC
    //                bits fraccionarios)
    //   termMon:     T = ROM_DATA_WIDTH-1 + shm
    // ------------------------------------------------------------------
    wire signed [NQ_ROM_PROD_WIDTH-1:0]  term1_2_0_sh  = term1_2_0_full_s4 >>> (ROM_DATA_WIDTH - 3 - TERM_FRAC + sh1_s4);
    wire signed [NQ_ROM_PROD_WIDTH-1:0]  term2_2_0_sh  = term2_2_0_full_s4 >>> (ROM_DATA_WIDTH - 3 - TERM_FRAC + sh2_s4);
    wire signed [NQ_ROM_PROD_WIDTH-1:0]  term1_2_0_rnd = term1_2_0_sh + $signed({{(NQ_ROM_PROD_WIDTH-1){1'b0}}, 1'b1});
    wire signed [NQ_ROM_PROD_WIDTH-1:0]  term2_2_0_rnd = term2_2_0_sh + $signed({{(NQ_ROM_PROD_WIDTH-1){1'b0}}, 1'b1});
    wire signed [NQ_PROD_WIDTH-1:0]      term1_2_0_w   = term1_2_0_rnd[NQ_PROD_WIDTH:1];
    wire signed [NQ_PROD_WIDTH-1:0]      term2_2_0_w   = term2_2_0_rnd[NQ_PROD_WIDTH:1];

    wire signed [MON_PROD_WIDTH-1:0] termMon_2_0_sh  = termMon_2_0_full_s4 >>> (ROM_DATA_WIDTH - 2 + shm_s4);
    wire signed [MON_PROD_WIDTH-1:0] termMon_2_0_rnd = termMon_2_0_sh + $signed({{(MON_PROD_WIDTH-1){1'b0}}, 1'b1});
    wire signed [Q_SIG_WIDTH-1:0]    termMon_2_0_w   = termMon_2_0_rnd[Q_SIG_WIDTH:1];

    // ------------------------------------------------------------------
    // _s5
    // ------------------------------------------------------------------
    reg                                  valid_s5, move_s5;
    reg  signed [DD_WIDTH-1:0]           dd_s5;
    reg  signed [NQ_PROD_WIDTH-1:0]      term1_2_0_s5, term2_2_0_s5;
    reg  signed [ROM_SIGNED_WIDTH-1:0]   term3_2_0_s5;
    reg         [Q_WIDTH-1:0]            qim1_s5, qi_s5, qip1_s5;
    reg  signed [Q_SIG_WIDTH-1:0]        termMon_2_0_s5;
    reg         [N_WIDTH-1:0]            ni_s5;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            valid_s5       <= 1'b0;
            move_s5        <= 1'b0;
            dd_s5          <= {DD_WIDTH{1'b0}};
            term1_2_0_s5   <= {NQ_PROD_WIDTH{1'b0}};
            term2_2_0_s5   <= {NQ_PROD_WIDTH{1'b0}};
            term3_2_0_s5   <= {ROM_SIGNED_WIDTH{1'b0}};
            termMon_2_0_s5 <= {Q_SIG_WIDTH{1'b0}};
            qim1_s5        <= {Q_WIDTH{1'b0}};
            qi_s5          <= {Q_WIDTH{1'b0}};
            qip1_s5        <= {Q_WIDTH{1'b0}};
            ni_s5          <= {N_WIDTH{1'b0}};
        end else begin
            valid_s5       <= valid_s4;
            move_s5        <= move_s4;
            dd_s5          <= dd_s4;
            term1_2_0_s5   <= term1_2_0_w;
            term2_2_0_s5   <= term2_2_0_w;
            term3_2_0_s5   <= term3_2_0_s4;
            termMon_2_0_s5 <= termMon_2_0_w;
            qim1_s5        <= qim1_s4;
            qi_s5          <= qi_s4;
            qip1_s5        <= qip1_s4;
            ni_s5          <= ni_s4;
        end
    end

    // ------------------------------------------------------------------
    // _s5 -> _s6: q_nuevo = qi + term3*(term1+term2), corrimiento fijo de
    // ROM_DATA_WIDTH+TERM_FRAC con redondeo
    // ------------------------------------------------------------------
    wire signed [SUM23_WIDTH-1:0]           sum23_w      = term1_2_0_s5 + term2_2_0_s5;
    wire signed [TERM3_SUM_PROD_WIDTH-1:0]  prod_full_w  = term3_2_0_s5 * sum23_w;
    wire signed [Q_SIG_WIDTH-1:0]           prod_fixed_w = (prod_full_w + (1 <<< (ROM_DATA_WIDTH+TERM_FRAC-1))) >>> (ROM_DATA_WIDTH+TERM_FRAC);
    wire signed [Q_WIDTH-1:0]               q_nuevo_w    = $signed({1'b0,qi_s5}) + prod_fixed_w;

    // ------------------------------------------------------------------
    // _s6
    // ------------------------------------------------------------------
    reg                             valid_s6, move_s6;
    reg  signed [DD_WIDTH-1:0]      dd_s6;
    reg         [Q_WIDTH-1:0]       q_nuevo_s6;
    reg  signed [Q_SIG_WIDTH-1:0]   termMon_2_0_s6;
    reg         [Q_WIDTH-1:0]       qim1_s6, qi_s6, qip1_s6;
    reg         [N_WIDTH-1:0]       ni_s6;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            valid_s6       <= 1'b0;
            move_s6        <= 1'b0;
            dd_s6          <= {DD_WIDTH{1'b0}};
            q_nuevo_s6     <= {Q_WIDTH{1'b0}};
            termMon_2_0_s6 <= {Q_SIG_WIDTH{1'b0}};
            qim1_s6        <= {Q_WIDTH{1'b0}};
            qi_s6          <= {Q_WIDTH{1'b0}};
            qip1_s6        <= {Q_WIDTH{1'b0}};
            ni_s6          <= {N_WIDTH{1'b0}};
        end else begin
            valid_s6       <= valid_s5;
            move_s6        <= move_s5;
            dd_s6          <= dd_s5;
            q_nuevo_s6     <= q_nuevo_w;
            termMon_2_0_s6 <= termMon_2_0_s5;
            qim1_s6        <= qim1_s5;
            qi_s6          <= qi_s5;
            qip1_s6        <= qip1_s5;
            ni_s6          <= ni_s5;
        end
    end

    // ------------------------------------------------------------------
    // Salida: parabolica si es monotona, si no lineal; n = n_i + dd
    // ------------------------------------------------------------------
    wire monotonic_w = (qim1_s6 < q_nuevo_s6) && (q_nuevo_s6 < qip1_s6);
    wire [Q_WIDTH-1:0] q_parabolic_w = monotonic_w ? q_nuevo_s6 : ($signed({1'b0,qi_s6}) + termMon_2_0_s6);
    wire        [N_WIDTH-1:0] n_parabolic_w = $signed({1'b0,ni_s6}) + ({{(N_WIDTH-DD_WIDTH+1){dd_s6[2]}}, dd_s6});

    // Camino sin movimiento: q_i/n_i retrasados LATENCY ciclos
    reg        [Q_WIDTH-1:0] q_byp [0:LATENCY-1];
    reg        [N_WIDTH-1:0] n_byp [0:LATENCY-1];
    integer k;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            for (k = 0; k < LATENCY; k = k + 1) begin
                q_byp[k] <= {Q_WIDTH{1'b0}};
                n_byp[k] <= {N_WIDTH{1'b0}};
            end
        end else begin
            q_byp[0] <= q_i;
            n_byp[0] <= n_i;
            for (k = 1; k < LATENCY; k = k + 1) begin
                q_byp[k] <= q_byp[k-1];
                n_byp[k] <= n_byp[k-1];
            end
        end
    end

    assign valid_out = valid_s6;
    assign q_out     = move_s6 ? q_parabolic_w : q_byp[LATENCY-1];
    assign n_out     = move_s6 ? n_parabolic_w : n_byp[LATENCY-1];

endmodule
