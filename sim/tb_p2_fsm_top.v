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
// tb_p2_fsm_top.v -- Una simulacion por estimulo: se envian MAX_SAMPLES
// muestras seguidas (5 iniciales + N_max) y el DUT entrega un checkpoint
// cada PASO_FINO muestras (CKPT_STEP). Se escriben los puntos del calendario
//     N = PASO_FINO, ..., LIMITE_FINO, LIMITE_FINO + STEP, ...
// en results_hw_<i>.txt ("N_hex mediana_hex", cabecera con Q_FRAC).
//
// Chequeos: N de cada checkpoint, llegada del resultado final, cantidad de
// checkpoints y de puntos, y final == ultimo checkpoint cuando coinciden en N.
//
// Rutas: <BASE_DIR>/stimulus_<DIST>/stimulus_<i>.txt
//        <BASE_DIR>/results_p2_<DIST>/results_hw_<i>.txt
// ============================================================================
`timescale 1ns/1ps

module tb_p2_fsm_top;

    parameter BASE_DIR    = "/home/volga/Desktop/Renzo_phd/P_square";
    parameter DIST        = "32_norm";

    parameter MAX_SAMPLES = 131077;        // 5 iniciales + N_max
    parameter PASO_FINO   = 64;            // = CKPT_STEP del DUT
    parameter LIMITE_FINO = 8192;          // multiplo de PASO_FINO
    parameter STEP        = 1024;          // multiplo de PASO_FINO
    parameter FILE_START  = 0;
    parameter NUM_FILES   = 100;

    localparam DATA_WIDTH = 32;
    parameter  Q_FRAC     = 8;
    parameter  TERM_FRAC  = 8;
    localparam Q_WIDTH    = DATA_WIDTH + Q_FRAC;
    localparam NUM_CONJ   = 9;
    parameter  N_WIDTH    = 18;            // 5 + ceil(N_max/NUM_CONJ) < 2^N_WIDTH
    localparam CNT_WIDTH  = 20;            // N_max < 2^CNT_WIDTH

    localparam N_MAX          = MAX_SAMPLES - 5;
    localparam CKPT_ESPERADOS = N_MAX / PASO_FINO;
    localparam TIMEOUT        = 1000;      // ciclos de espera del resultado final

    reg                     clk;
    reg                     rst_n;
    reg                     valid_in;
    reg  [DATA_WIDTH-1:0]   data_in;

    wire                    valid_out;
    wire [Q_WIDTH-1:0]      mediana_o;
    wire [CNT_WIDTH-1:0]    n_muestras_o;
    wire                    fin_flujo_o;

    reg [DATA_WIDTH-1:0] samples [0:MAX_SAMPLES-1];

    integer fin;
    integer fout;
    integer status;

    integer i;      // archivo
    integer j;      // lectura
    integer k;      // muestra enviada
    integer espera;

    // Estado del monitor (se reinicia en cada archivo)
    integer n_ckpt;
    integer n_escritos;
    integer puntos_esperados;
    integer ultimo_n;
    integer ultimo_escrito;
    integer errores_archivo;
    integer errores_total;
    reg [Q_WIDTH-1:0] ultima_mediana;
    reg     fin_visto;

    reg [DATA_WIDTH-1:0] value;

    reg [8*256-1:0] stim_file;
    reg [8*256-1:0] res_file;

    p2_fsm_top #(
        .DATA_WIDTH (DATA_WIDTH),
        .N_WIDTH    (N_WIDTH),
        .Q_FRAC     (Q_FRAC),
        .TERM_FRAC  (TERM_FRAC),
        .NUM_CONJ   (NUM_CONJ),
        .CKPT_STEP  (PASO_FINO),
        .CNT_WIDTH  (CNT_WIDTH)
    ) dut (
        .clk          (clk),
        .rst_n        (rst_n),
        .valid_in     (valid_in),
        .data_in      (data_in),
        .valid_out    (valid_out),
        .mediana_o    (mediana_o),
        .n_muestras_o (n_muestras_o),
        .fin_flujo_o  (fin_flujo_o)
    );

    initial begin
        clk = 0;
        forever #5 clk = ~clk;
    end

    // Las entradas cambian con <= despues de un flanco
    task reset_dut;
    begin
        rst_n    <= 1'b0;
        valid_in <= 1'b0;
        data_in  <= {DATA_WIDTH{1'b0}};
        repeat(5) @(posedge clk);
        rst_n    <= 1'b1;
        repeat(5) @(posedge clk);
    end
    endtask

    task read_stimulus;
        input integer idx;
        begin
            $sformat(stim_file, "%s/stimulus_%s/stimulus_%0d.txt", BASE_DIR, DIST, idx);

            fin = $fopen(stim_file, "r");
            if (fin == 0) begin
                $display("ERROR: No se pudo abrir %0s", stim_file);
                $finish;
            end

            for (j = 0; j < MAX_SAMPLES; j = j + 1) begin
                status = $fscanf(fin, "%h\n", value);
                if (status != 1) begin
                    $display("ERROR: %0s tiene menos de %0d muestras.", stim_file, MAX_SAMPLES);
                    $finish;
                end
                samples[j] = value;
            end

            $fclose(fin);
            $display("Leidas %0d muestras de %0s.", MAX_SAMPLES, stim_file);
        end
    endtask

    function es_punto;
        input integer n;
        begin
            if (n <= LIMITE_FINO) es_punto = ((n % PASO_FINO) == 0);
            else                  es_punto = (((n - LIMITE_FINO) % STEP) == 0);
        end
    endfunction

    // Monitor: escribe cada punto del calendario en cuanto sale del DUT
    always @(posedge clk) begin
        if (valid_out) begin
            if (!fin_flujo_o) begin
                n_ckpt = n_ckpt + 1;
                if (n_muestras_o != n_ckpt * PASO_FINO) begin
                    $display("ERROR: checkpoint %0d con N = %0d (se esperaba %0d)",
                             n_ckpt, n_muestras_o, n_ckpt * PASO_FINO);
                    errores_archivo = errores_archivo + 1;
                end
                if (es_punto(n_muestras_o)) begin
                    $fdisplay(fout, "%0h %0h", n_muestras_o, mediana_o);
                    $display("  N = %7d   mediana = %h (%0.4f)", n_muestras_o, mediana_o, mediana_o * 1.0 / (1 << Q_FRAC));
                    n_escritos     = n_escritos + 1;
                    ultimo_escrito = n_muestras_o;
                end
                ultimo_n       = n_muestras_o;
                ultima_mediana = mediana_o;
            end else begin
                fin_visto = 1'b1;
                if (n_muestras_o != N_MAX) begin
                    $display("ERROR: resultado final con N = %0d (se esperaba %0d)", n_muestras_o, N_MAX);
                    errores_archivo = errores_archivo + 1;
                end
                if (n_muestras_o == ultimo_n && mediana_o != ultima_mediana) begin
                    $display("ERROR: final (%h) distinto del ultimo checkpoint (%h) con N = %0d",
                             mediana_o, ultima_mediana, n_muestras_o);
                    errores_archivo = errores_archivo + 1;
                end
                if (n_muestras_o != ultimo_escrito)
                    $fdisplay(fout, "%0h %0h", n_muestras_o, mediana_o);
                $display("  Final: N = %0d   mediana = %h (%0.4f)", n_muestras_o, mediana_o, mediana_o * 1.0 / (1 << Q_FRAC));
            end
        end
    end

    initial begin

        rst_n         = 1'b0;
        valid_in      = 1'b0;
        data_in       = {DATA_WIDTH{1'b0}};
        n_ckpt        = 0;
        n_escritos    = 0;
        ultimo_n      = -1;
        ultimo_escrito = -1;
        fin_visto     = 1'b0;
        errores_total = 0;

        if ((PASO_FINO < NUM_CONJ) || (STEP % PASO_FINO != 0) || (LIMITE_FINO % PASO_FINO != 0)) begin
            $display("ERROR: PASO_FINO = %0d debe ser >= %0d y dividir a STEP = %0d y a LIMITE_FINO = %0d.",
                     PASO_FINO, NUM_CONJ, STEP, LIMITE_FINO);
            $finish;
        end
        puntos_esperados = 0;
        for (k = PASO_FINO; k <= N_MAX; k = k + PASO_FINO)
            if (es_punto(k)) puntos_esperados = puntos_esperados + 1;
        $display("Calendario: paso %0d hasta N = %0d, paso %0d hasta N = %0d -> %0d puntos por archivo.",
                 PASO_FINO, LIMITE_FINO, STEP, N_MAX, puntos_esperados);

        if ((5 + (N_MAX + NUM_CONJ - 1) / NUM_CONJ) >= (1 << N_WIDTH)) begin
            $display("ERROR: N_WIDTH = %0d no alcanza para %0d muestras por conjunto.",
                     N_WIDTH, 5 + (N_MAX + NUM_CONJ - 1) / NUM_CONJ);
            $finish;
        end
        if (N_MAX >= (1 << CNT_WIDTH)) begin
            $display("ERROR: CNT_WIDTH = %0d no alcanza para N_max = %0d.", CNT_WIDTH, N_MAX);
            $finish;
        end

        for (i = FILE_START; i < FILE_START + NUM_FILES; i = i + 1) begin

            $display("===========================================");
            $display("Procesando fichero de estimulo %0d", i);
            $display("===========================================");

            read_stimulus(i);

            $sformat(res_file, "%s/results_p2_%s/results_hw_%0d.txt", BASE_DIR, DIST, i);
            fout = $fopen(res_file, "w");
            if (fout == 0) begin
                $display("ERROR: No se pudo crear %0s", res_file);
                $finish;
            end
            $fdisplay(fout, "#Muestras Mediana Q_FRAC=%0d", Q_FRAC);   // lo lee test_vivado_new.py

            n_ckpt          = 0;
            n_escritos      = 0;
            ultimo_n        = -1;
            ultimo_escrito  = -1;
            fin_visto       = 1'b0;
            errores_archivo = 0;

            reset_dut();

            // Una muestra por ciclo; el flujo termina al bajar valid_in
            for (k = 0; k < MAX_SAMPLES; k = k + 1) begin
                valid_in <= 1'b1;
                data_in  <= samples[k];
                @(posedge clk);
            end
            valid_in <= 1'b0;
            data_in  <= {DATA_WIDTH{1'b0}};

            espera = 0;
            while (!fin_visto && espera < TIMEOUT) begin
                @(posedge clk);
                espera = espera + 1;
            end
            if (!fin_visto) begin
                $display("ERROR: no llego el resultado final tras %0d ciclos", TIMEOUT);
                errores_archivo = errores_archivo + 1;
            end
            if (n_ckpt != CKPT_ESPERADOS) begin
                $display("ERROR: %0d checkpoints del DUT (se esperaban %0d)", n_ckpt, CKPT_ESPERADOS);
                errores_archivo = errores_archivo + 1;
            end
            if (n_escritos != puntos_esperados) begin
                $display("ERROR: %0d puntos escritos (se esperaban %0d)", n_escritos, puntos_esperados);
                errores_archivo = errores_archivo + 1;
            end

            repeat(10) @(posedge clk);
            $fclose(fout);

            errores_total = errores_total + errores_archivo;
            $display("stimulus_%0d: %0d puntos, %0d errores -> %0s",
                     i, n_escritos, errores_archivo, res_file);
        end

        $display("-----------------------------------------");
        $display("Todas las simulaciones finalizadas. Errores totales: %0d", errores_total);
        $display("-----------------------------------------");

        $finish;
    end

endmodule
