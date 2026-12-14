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
// tb_median_buck_windowed.v -- Una simulacion por estimulo con dos instancias
// de median_buck_wind (2^BITS_A y 2^BITS_B buckets, MODO_ACUMULATIVO = 1) que
// reciben las mismas muestras. Las ventanas siguen el calendario de
// tb_p2_fsm_top.v:
//     N = PASO_FINO, ..., LIMITE_FINO, LIMITE_FINO + STEP, ...
// y el checkpoint N usa las primeras N + OFFSET_INI muestras, como el P^2.
//
// El tb espera listo_o de ambas instancias tras el reset y al cerrar cada
// ventana; una muestra enviada con listo_o = 0 cuenta como error.
//
// Rutas: <BASE_DIR>/stimulus_<DIST>/stimulus_<i>.txt
//        <BASE_DIR>/results_buck<2^BITS>_<DIST>/results_hw_<i>.txt (deben existir)
// ============================================================================
`timescale 1ns/1ps

module tb_median_buck_wind;

    parameter BASE_DIR    = "/home/volga/Desktop/Renzo_phd/P_square";
    parameter DIST        = "32_norm";

    parameter MAX_SAMPLES = 131077;        // 5 iniciales + N_max
    parameter PASO_FINO   = 64;
    parameter LIMITE_FINO = 8192;          // multiplo de PASO_FINO
    parameter STEP        = 1024;
    parameter OFFSET_INI  = 5;             // muestras iniciales del P^2
    parameter FILE_START  = 0;
    parameter NUM_FILES   = 100;

    // NUM_BUCKS_LISTA de test_vivado_new.py debe ser [2^BITS_A, 2^BITS_B]
    parameter BITS_A      = 8;            // 256 buckets
    parameter BITS_B      = 9;            // 512 buckets

    localparam DATA_WIDTH  = 32;
    localparam ARCH_WIDTH  = 32;           // ancho de las muestras del archivo (se usan los bits altos)
    localparam REGS_WIDTH  = 36;
    localparam NB_A        = 1 << BITS_A;
    localparam NB_B        = 1 << BITS_B;
    localparam NB_MAX      = (NB_A > NB_B) ? NB_A : NB_B;

    localparam N_MAX       = MAX_SAMPLES - OFFSET_INI;
    localparam TIMEOUT     = 2 * NB_MAX + 32;   // ciclos de borrado o de recorrido

    reg                     clk;
    reg                     rst_n;
    reg                     valid_in;
    reg [ARCH_WIDTH-1:0]    data_arch;
    reg [DATA_WIDTH-1:0]    data_in;

    reg [REGS_WIDTH-1:0]    total_samples;

    wire                    valid_out_a, valid_out_b;
    wire [DATA_WIDTH-1:0]   mediana_a,   mediana_b;
    wire                    listo_a,     listo_b;
    wire                    listos = listo_a && listo_b;

    reg [ARCH_WIDTH-1:0] samples [0:MAX_SAMPLES-1];

    integer fin;
    integer fout_a, fout_b;
    integer status;

    integer i;          // archivo
    integer j;          // lectura
    integer k;          // muestra enviada
    integer proximo;    // muestras enviadas al cerrar la proxima ventana
    integer n_actual;
    integer n_sig;
    integer n_ckpt;
    integer puntos_esperados;
    integer espera;
    integer errores_archivo;
    integer errores_total;

    reg [ARCH_WIDTH-1:0] value;

    reg [8*256-1:0] stim_file;
    reg [8*256-1:0] res_file_a, res_file_b;

    median_buck_wind #(
        .DATA_WIDTH       (DATA_WIDTH),
        .REGS_WIDTH       (REGS_WIDTH),
        .BUCKET_BITS      (BITS_A),
        .NUM_BUCKETS      (NB_A),
        .MODO_ACUMULATIVO (1)
    ) dut_a (
        .clk            (clk),
        .rst_n          (rst_n),
        .valid_in       (valid_in),
        .frame_done     (1'b0),
        .data_in        (data_in),
        .total_samples  (total_samples),
        .valid_out      (valid_out_a),
        .mediana_o      (mediana_a),
        .listo_o        (listo_a)
    );

    median_buck_wind #(
        .DATA_WIDTH       (DATA_WIDTH),
        .REGS_WIDTH       (REGS_WIDTH),
        .BUCKET_BITS      (BITS_B),
        .NUM_BUCKETS      (NB_B),
        .MODO_ACUMULATIVO (1)
    ) dut_b (
        .clk            (clk),
        .rst_n          (rst_n),
        .valid_in       (valid_in),
        .frame_done     (1'b0),
        .data_in        (data_in),
        .total_samples  (total_samples),
        .valid_out      (valid_out_b),
        .mediana_o      (mediana_b),
        .listo_o        (listo_b)
    );

    // Captura de las medianas (pulsos de un ciclo, no necesariamente
    // simultaneos) y cuenta de muestras descartadas
    integer            n_val_a, n_val_b;
    reg [DATA_WIDTH-1:0] med_a, med_b;
    integer            descartadas;

    always @(posedge clk) begin
        if (!rst_n) begin
            n_val_a     <= 0;
            n_val_b     <= 0;
            descartadas <= 0;
        end else begin
            if (valid_out_a) begin n_val_a <= n_val_a + 1; med_a <= mediana_a; end
            if (valid_out_b) begin n_val_b <= n_val_b + 1; med_b <= mediana_b; end
            if (valid_in && !listos) descartadas <= descartadas + 1;
        end
    end

    initial begin
        clk = 0;
        forever #5 clk = ~clk;
    end

    // Reset y espera del borrado de la BRAM
    task reset_dut;
    begin
        rst_n     <= 1'b0;
        valid_in  <= 1'b0;
        data_arch <= {ARCH_WIDTH{1'b0}};
        data_in   <= {DATA_WIDTH{1'b0}};
        repeat(5) @(posedge clk);
        rst_n     <= 1'b1;
        @(posedge clk);
        espera = 0;
        while (!listos && espera < TIMEOUT) begin
            @(posedge clk);
            espera = espera + 1;
        end
        if (!listos) begin
            $display("ERROR: el borrado de la BRAM no termino tras %0d ciclos", TIMEOUT);
            $finish;
        end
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

    task abrir_resultado;
        input  [8*256-1:0] ruta;
        output integer     fd;
        begin
            fd = $fopen(ruta, "w");
            if (fd == 0) begin
                $display("ERROR: No se pudo crear %0s (¿existe la carpeta?)", ruta);
                $finish;
            end
            $fdisplay(fd, "#Muestras Mediana");
        end
    endtask

    // N del punto que sigue a n
    function integer siguiente;
        input integer n;
        begin
            if (n < LIMITE_FINO) siguiente = n + PASO_FINO;
            else                 siguiente = n + STEP;
        end
    endfunction

    initial begin

        rst_n         = 1'b0;
        valid_in      = 1'b0;
        data_arch     = {ARCH_WIDTH{1'b0}};
        data_in       = {DATA_WIDTH{1'b0}};
        total_samples = 0;
        errores_total = 0;

        if (LIMITE_FINO % PASO_FINO != 0) begin
            $display("ERROR: LIMITE_FINO = %0d debe ser multiplo de PASO_FINO = %0d.", LIMITE_FINO, PASO_FINO);
            $finish;
        end
        puntos_esperados = 0;
        for (n_sig = siguiente(0); n_sig <= N_MAX; n_sig = siguiente(n_sig))
            puntos_esperados = puntos_esperados + 1;
        $display("Calendario: paso %0d hasta N = %0d, paso %0d hasta N = %0d -> %0d puntos por archivo.",
                 PASO_FINO, LIMITE_FINO, STEP, N_MAX, puntos_esperados);
        $display("Histogramas: %0d y %0d buckets.", NB_A, NB_B);

        for (i = FILE_START; i < FILE_START + NUM_FILES; i = i + 1) begin

            $display("===========================================");
            $display("Procesando fichero de estimulo %0d", i);
            $display("===========================================");

            read_stimulus(i);

            $sformat(res_file_a, "%s/results_buck%0d_%s/results_hw_%0d.txt", BASE_DIR, NB_A, DIST, i);
            $sformat(res_file_b, "%s/results_buck%0d_%s/results_hw_%0d.txt", BASE_DIR, NB_B, DIST, i);
            abrir_resultado(res_file_a, fout_a);
            abrir_resultado(res_file_b, fout_b);

            n_ckpt          = 0;
            errores_archivo = 0;
            n_actual        = 0;
            n_sig           = siguiente(0);
            proximo         = n_sig + OFFSET_INI;

            // La primera ventana incluye las muestras iniciales del P^2
            total_samples <= n_sig + OFFSET_INI;
            reset_dut();

            for (k = 0; k < MAX_SAMPLES; k = k + 1) begin
                data_arch = samples[k];
                valid_in <= 1'b1;
                data_in  <= data_arch[ARCH_WIDTH-1 : ARCH_WIDTH-DATA_WIDTH];
                @(posedge clk);

                if (k + 1 == proximo) begin
                    // Ventana cerrada: pausa hasta tener las dos medianas
                    valid_in <= 1'b0;
                    espera = 0;
                    while ((n_val_a < n_ckpt + 1 || n_val_b < n_ckpt + 1 || !listos) && espera < TIMEOUT) begin
                        @(posedge clk);
                        espera = espera + 1;
                    end
                    if (n_val_a < n_ckpt + 1 || n_val_b < n_ckpt + 1) begin
                        $display("ERROR: sin valid_out tras %0d ciclos (N = %0d)", TIMEOUT, proximo - OFFSET_INI);
                        errores_archivo = errores_archivo + 1;
                    end

                    n_ckpt = n_ckpt + 1;
                    $fdisplay(fout_a, "%0h %0h", proximo - OFFSET_INI, med_a);
                    $fdisplay(fout_b, "%0h %0h", proximo - OFFSET_INI, med_b);
                    $display("  N = %6d   mediana %0d b = %4h (%0d)   mediana %0d b = %4h (%0d)",
                             proximo - OFFSET_INI, NB_A, med_a, med_a, NB_B, med_b, med_b);

                    // La ventana siguiente llega hasta el proximo punto
                    n_actual = n_sig;
                    n_sig    = siguiente(n_actual);
                    total_samples <= n_sig - n_actual;
                    proximo  = n_sig + OFFSET_INI;
                end
            end
            valid_in <= 1'b0;
            data_in  <= {DATA_WIDTH{1'b0}};

            if (n_ckpt != puntos_esperados) begin
                $display("ERROR: %0d puntos (se esperaban %0d)", n_ckpt, puntos_esperados);
                errores_archivo = errores_archivo + 1;
            end

            repeat(10) @(posedge clk);
            $fclose(fout_a);
            $fclose(fout_b);

            if (descartadas != 0) begin
                $display("ERROR: %0d muestras llegaron con listo_o = 0", descartadas);
                errores_archivo = errores_archivo + 1;
            end

            errores_total = errores_total + errores_archivo;
            $display("stimulus_%0d: %0d puntos, %0d errores -> %0s, %0s",
                     i, n_ckpt, errores_archivo, res_file_a, res_file_b);
        end

        $display("-----------------------------------------");
        $display("Todas las simulaciones finalizadas. Errores totales: %0d", errores_total);
        $display("-----------------------------------------");

        $finish;
    end

endmodule
