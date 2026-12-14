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
# test_vivado_new.py -- Compara la mediana P^2 (SW y HW) y la de buckets (SW y
# HW) contra la mediana exacta en funcion de N, sobre NUM_FILES realizaciones.
#
#   - code_test.c se compila una vez y se ejecuta una vez por estimulo;
#     imprime "MED <TAG> <N> <valor>" en cada punto del calendario.
#   - Los resultados HW (results_hw_<i>.txt: cabecera + "N_hex mediana_hex")
#     los escriben tb_p2_fsm_top.v y tb_median_buck_windowed.v.
#   - N no cuenta las 5 muestras iniciales: cada metodo ve las primeras N + 5.
#   - Error de rango normalizado: |F_n(T) - 1/2|, con F_n la distribucion
#     empirica de las N + 5 muestras (las iguales a T cuentan 1/2).
#   - Los maximos (figuras 6 y 8) se toman punto a punto sobre los archivos.
#
# Uso: python3 test_vivado_new.py [--dist norm] [--num-files 100] [--bits 16] [--xlog]
# ============================================================================
import os
import argparse
import subprocess
import re
import sys
import numpy as np
import matplotlib.pyplot as plt

NUM_CONJUNTOS   = 9            # = NUM_CONJ de p2_fsm_top.v
NUM_MARCADORES  = 5
NUM_FILES       = 100
NUM_BUCKS_LISTA = [256, 512]   # = 2^BITS_A, 2^BITS_B de tb_median_buck_windowed.v
DIST            = "norm"       # sufijo de stimulus_<DIST>, results_p2_<DIST> y results_buck<n>_<DIST>

# Calendario (= PASO_FINO / LIMITE_FINO / STEP de los tb):
#   N = PASO_FINO, ..., LIMITE_FINO, LIMITE_FINO + PASO, ..., N_MAX
PASO_FINO       = 64
LIMITE_FINO     = 8192
PASO            = 1024
N_MAX           = 8192         # el estimulo debe tener al menos N_MAX + 5 muestras

BITS            = 16           # ancho de las muestras (= DATA_WIDTH de los tb)
FRAC_BITS       = 0            # bits fraccionarios del HW si la cabecera no trae Q_FRAC
TABLA_N         = [256, 512, 1024, 4096, 16384, 65536]   # columnas de la tabla del paper
XLOG            = False


def calendario():
    """N en los que hay resultado (misma regla que code_test.c y los tb)."""
    fino   = list(range(PASO_FINO, LIMITE_FINO + 1, PASO_FINO)) if LIMITE_FINO > 0 else []
    grueso = list(range(LIMITE_FINO + PASO, N_MAX + 1, PASO))
    return fino + grueso


BASE_DIR        = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
C_DIR           = os.path.join(BASE_DIR, "C_impl")
C_SOURCE        = os.path.join(C_DIR, "code_test.c")
MED_LIB_DIR     = os.path.join(BASE_DIR, "median_lib")
MED_LIB_SOURCE  = os.path.join(MED_LIB_DIR, "median.c")
P2_LIB_DIR      = os.path.join(BASE_DIR, "p2_lib")
P2_LIB_SOURCE   = os.path.join(P2_LIB_DIR, "p_square.c")
BINARIO         = os.path.join(C_DIR, "code_test")
FIGS_DIR_BASE   = os.path.join(BASE_DIR, "figs")


def directorios(dist):
    """Directorios de estimulos, resultados HW y figuras de una distribucion."""
    dirs = dict(
        stimulus = os.path.join(BASE_DIR, f"stimulus_{dist}"),
        p2_hw    = os.path.join(BASE_DIR, f"results_p2_{dist}"),
        figs     = os.path.join(FIGS_DIR_BASE, dist),
    )
    for nb in NUM_BUCKS_LISTA:
        dirs[f"buck{nb}_hw"] = os.path.join(BASE_DIR, f"results_buck{nb}_{dist}")
    return dirs


# Metodos (orden = orden de las curvas; las HW van con linea discontinua).
# "sw": la clave es el TAG de code_test.c y habilita su calculo (-DEN_<clave>).
# "hw": se lee del directorio indicado en HW_DIRS.
METODOS = [
    # clave       etiqueta        marcador  origen
    ("P2_PROM",  "P2 MEAN",       "o",      "sw"),
    ("P2_GLOB",  "P2 GLOB",       "D",      "sw"),
    ("P2_HW",    "P2 HW",         "^",      "hw"),
]
MARCADORES_BUCK = ["s", "P", "X", "*", "h"]
for _k, _nb in enumerate(NUM_BUCKS_LISTA):
    _m = MARCADORES_BUCK[_k % len(MARCADORES_BUCK)]
    METODOS.append((f"BUCK{_nb}",    f"SW BUCK {_nb}", _m, "sw"))
    METODOS.append((f"BUCK{_nb}_HW", f"HW BUCK {_nb}", _m, "hw"))

TAG_EXACTA = "EXACTA"

HW_DIRS = {"P2_HW": "p2_hw"}
HW_DIRS.update({f"BUCK{nb}_HW": f"buck{nb}_hw" for nb in NUM_BUCKS_LISTA})

CLAVES     = [m[0] for m in METODOS]
CLAVES_SW  = [m[0] for m in METODOS if m[3] == "sw"]
CLAVES_HW  = [m[0] for m in METODOS if m[3] == "hw"]
RE_BUCK    = re.compile(r"^BUCK(\d+)$")

RE_Q_FRAC  = re.compile(r"Q_FRAC\s*=\s*(\d+)")
RE_MEDIANA = re.compile(r"^MED\s+(\w+)\s+(\d+)\s+(-?\d+(?:\.\d+)?(?:[eE][-+]?\d+)?)\s*$", re.MULTILINE)


def hw_a_float(hex_string, frac_bits):
    """Valor hexadecimal del HW con frac_bits fraccionarios -> float."""
    return int(hex_string, 16) / (1 << frac_bits)


def leer_resultado_hw(clave, file_index, dirs):
    """{N: mediana} de results_hw_<file_index>.txt de la fuente HW 'clave'."""
    ruta = os.path.join(dirs[HW_DIRS[clave]], f"results_hw_{file_index}.txt")
    resultados = {}

    with open(ruta, "r") as f:
        m         = RE_Q_FRAC.search(next(f))
        frac_bits = int(m.group(1)) if m else FRAC_BITS
        for line in f:
            if not line.strip():
                continue
            n_hex, median_hex = line.split()
            resultados[int(n_hex, 16)] = hw_a_float(median_hex, frac_bits)

    return resultados


def leer_muestras_stimulus(file_index, dirs):
    """Muestras de stimulus_<file_index>.txt (hex, una por linea)."""
    ruta = os.path.join(dirs["stimulus"], f"stimulus_{file_index}.txt")

    with open(ruta, "r") as f:
        valores = [int(linea.strip(), 16) for linea in f if linea.strip()]

    return np.array(valores, dtype=float)


def compilar() -> bool:
    """Compila code_test.c con los metodos SW de METODOS."""
    habilitados = ["-DEN_DESDE_CMDLINE"] + [f"-DEN_{clave}" for clave in CLAVES_SW
                                            if not RE_BUCK.match(clave)]
    tamanos = [RE_BUCK.match(clave).group(1) for clave in CLAVES_SW if RE_BUCK.match(clave)]
    if tamanos:
        habilitados += ["-DEN_BUCK", f"-DLISTA_BUCKS={','.join(tamanos)}"]
    resultado = subprocess.run(
        [
            "gcc",
            C_SOURCE,
            MED_LIB_SOURCE,
            "-I", MED_LIB_DIR,
            P2_LIB_SOURCE,
            "-I", P2_LIB_DIR,
            "-O2",
            f"-DNUM_CONJUNTOS={NUM_CONJUNTOS}",
            f"-DPASO_MUESTRAS={PASO}",
            f"-DMUESTRAS_MAX={N_MAX}",
            f"-DPASO_FINO={PASO_FINO}",
            f"-DLIMITE_FINO={LIMITE_FINO}",
            f"-DDATA_BITS={BITS}",
            *habilitados,
            "-lm",
            "-o",
            BINARIO,
        ],
        cwd=C_DIR,
        capture_output=True,
        text=True,
    )
    if resultado.returncode != 0:
        print("[ERROR] Fallo la compilacion de code_test.c", file=sys.stderr)
        print(resultado.stderr, file=sys.stderr)
        return False
    return True


def correr_y_parsear(file_index, dirs, N_values):
    """{TAG: {N: mediana}} de code_test sobre un estimulo, o None si falta algo."""
    ruta = os.path.join(dirs["stimulus"], f"stimulus_{file_index}.txt")
    resultado = subprocess.run([BINARIO, ruta, str(PASO), str(N_MAX), str(PASO_FINO), str(LIMITE_FINO)],
                               capture_output=True, text=True, cwd=C_DIR)

    medianas = {}
    for tag, n, valor in RE_MEDIANA.findall(resultado.stdout):
        medianas.setdefault(tag, {})[int(n)] = float(valor)

    faltan = [tag for tag in CLAVES_SW + [TAG_EXACTA]
              if tag not in medianas or any(n not in medianas[tag] for n in N_values)]
    if resultado.returncode != 0 or faltan:
        print(f"[ADVERTENCIA] stimulus_{file_index}: faltan medianas en la salida del C: {', '.join(faltan)}")
        print(resultado.stderr, file=sys.stderr)
        return None

    return medianas


def error_rango(ordenadas, T):
    """|F(T) - 1/2| en %, sobre las muestras ordenadas (las iguales a T pesan 1/2)."""
    menores = np.searchsorted(ordenadas, T, side="left")
    iguales = np.searchsorted(ordenadas, T, side="right") - menores
    return 100.0 * abs((menores + 0.5 * iguales) / ordenadas.size - 0.5)


def mean_std(valores):
    """Media y desviacion estandar muestral."""
    arr = np.asarray(valores, dtype=float)
    if arr.size == 0:
        return float("nan"), float("nan")
    if arr.size == 1:
        return float(arr[0]), 0.0
    return float(arr.mean()), float(arr.std(ddof=1))


def rmse(valores):
    arr = np.asarray(valores, dtype=float)
    if arr.size == 0:
        return float("nan")
    return float(np.sqrt(np.mean(arr**2)))


def mean_or_nan(valores):
    arr = np.asarray(valores, dtype=float)
    if arr.size == 0:
        return float("nan")
    return float(arr.mean())


def max_or_nan(valores):
    arr = np.asarray(valores, dtype=float)
    if arr.size == 0:
        return float("nan")
    return float(arr.max())


def por_punto(funcion, datos):
    """Aplica 'funcion' a la lista de cada punto N, para cada metodo."""
    return {clave: [funcion(v) for v in listas] for clave, listas in datos.items()}


def trazar(ax, N_values, series, prefijo=""):
    """Una curva por metodo, en el orden de METODOS."""
    for clave, etiqueta, marcador, origen in METODOS:
        ax.plot(N_values, series[clave], marker=marcador, markersize=3,
                linestyle="--" if origen == "hw" else "-", label=f"{prefijo}{etiqueta}")
    if XLOG:
        ax.set_xscale("log", base=2)


def reportar_peor_caso(err_abs, archivo_de, N_values):
    """Archivos que dan el error maximo de la figura 6 y en cuantos puntos."""
    print("\n[INFO] Peor caso por punto (figura 6): archivo que da el maximo")
    for clave, etiqueta, _, _ in METODOS:
        cuenta = {}
        for idx in range(len(N_values)):
            if not err_abs[clave][idx]:
                continue
            j = int(np.argmax(err_abs[clave][idx]))
            cuenta[archivo_de[idx][j]] = cuenta.get(archivo_de[idx][j], 0) + 1
        top = sorted(cuenta.items(), key=lambda kv: -kv[1])[:5]
        texto = ", ".join(f"stimulus_{a} ({c} puntos)" for a, c in top)
        print(f"  {etiqueta:12s}: {texto}")


def main():

    global XLOG, BITS

    ap = argparse.ArgumentParser()
    ap.add_argument("--dist", default=DIST,
                    help="sufijo de stimulus_<dist>/results_p2_<dist>/results_buck<n>_<dist> (default: %(default)s)")
    ap.add_argument("--num-files", type=int, default=NUM_FILES,
                    help="cantidad de archivos de estimulo a promediar (default: %(default)s)")
    ap.add_argument("--bits", type=int, default=BITS, choices=range(1, 33), metavar="{1..32}",
                    help="ancho de las muestras del estimulo (= DATA_WIDTH de los tb) (default: %(default)s)")
    ap.add_argument("--xlog", action="store_true",
                    help="eje N en escala logaritmica")
    args = ap.parse_args()

    XLOG = args.xlog
    BITS = args.bits

    dist      = args.dist
    num_files = args.num_files
    dirs      = directorios(dist)

    N_values = calendario()
    n_puntos = len(N_values)

    if not compilar():
        sys.exit(1)

    # Por metodo, una lista por punto N con un valor por archivo procesado
    def nueva():
        return {clave: [[] for _ in range(n_puntos)] for clave in CLAVES}

    err_abs        = nueva()   # |error relativo| (%)
    err_sig        = nueva()   # error relativo con signo (%)
    err_norm_range = nueva()   # |error| / rango (%)
    err_norm_iqr   = nueva()   # |error| / IQR (%)
    err_rank       = nueva()   # error de rango normalizado (%)
    medianas       = nueva()
    medianas_exact = [[] for _ in range(n_puntos)]
    archivo_de     = [[] for _ in range(n_puntos)]   # archivo de cada valor guardado
    archivos_ok    = 0

    for i in range(num_files):

        print(f"[INFO] {dist}: archivo de estimulo {i} de {num_files-1}...")

        medianas_hw_i = {}
        for clave in CLAVES_HW:
            try:
                medianas_hw_i[clave] = leer_resultado_hw(clave, i, dirs)
            except FileNotFoundError:
                print(f"[ADVERTENCIA] No se encontro results_hw_{i}.txt en {dirs[HW_DIRS[clave]]} ({clave}), se omite este archivo.")
                break
        if len(medianas_hw_i) != len(CLAVES_HW):
            continue

        medianas_sw = correr_y_parsear(i, dirs, N_values)
        if medianas_sw is None:
            continue

        try:
            muestras_stim_i = leer_muestras_stimulus(i, dirs)
        except FileNotFoundError:
            print(f"[ADVERTENCIA] No se encontro stimulus_{i}.txt; se omitira el calculo de rango/IQR para este archivo.")
            muestras_stim_i = None

        if muestras_stim_i is not None and muestras_stim_i.size >= NUM_MARCADORES + N_MAX:
            prefijo   = muestras_stim_i[:NUM_MARCADORES + N_MAX]
            max_acum  = np.maximum.accumulate(prefijo)
            min_acum  = np.minimum.accumulate(prefijo)
            ordenadas = np.empty(0)          # muestras vistas, ordenadas
            usadas    = 0
        else:
            prefijo = None

        archivos_ok += 1
        for idx, n_total in enumerate(N_values):

            # Insercion incremental de las muestras nuevas en 'ordenadas'
            if prefijo is not None:
                nuevas    = np.sort(prefijo[usadas:NUM_MARCADORES + n_total])
                ordenadas = np.insert(ordenadas, np.searchsorted(ordenadas, nuevas, side="right"), nuevas)
                usadas    = NUM_MARCADORES + n_total

            mediana_exacta_run = medianas_sw[TAG_EXACTA][n_total]

            faltan_hw = [clave for clave in CLAVES_HW if n_total not in medianas_hw_i[clave]]
            if faltan_hw:
                print(f"[ADVERTENCIA] No hay dato de HW para N={n_total} ({', '.join(faltan_hw)}) en results_hw_{i}.txt, se omite este punto.")
                continue

            if mediana_exacta_run == 0.0:
                continue                     # sin error relativo posible

            estimaciones = {clave: medianas_sw[clave][n_total] for clave in CLAVES_SW}
            estimaciones.update({clave: medianas_hw_i[clave][n_total] for clave in CLAVES_HW})

            rango = iqr = 0.0
            if prefijo is not None:
                ultimo = NUM_MARCADORES + n_total - 1
                rango  = max_acum[ultimo] - min_acum[ultimo]
                q1, q3 = np.percentile(ordenadas, [25, 75])
                iqr    = q3 - q1

            for clave, estimacion in estimaciones.items():
                signed_pct = 100.0 * (estimacion - mediana_exacta_run) / mediana_exacta_run
                abs_err    = abs(estimacion - mediana_exacta_run)

                err_abs[clave][idx].append(abs(signed_pct))
                err_sig[clave][idx].append(signed_pct)
                medianas[clave][idx].append(estimacion)

                if rango > 0:
                    err_norm_range[clave][idx].append(100.0 * abs_err / rango)
                if iqr > 0:
                    err_norm_iqr[clave][idx].append(100.0 * abs_err / iqr)
                if prefijo is not None:
                    err_rank[clave][idx].append(error_rango(ordenadas, estimacion))

            medianas_exact[idx].append(mediana_exacta_run)
            archivo_de[idx].append(i)

    print(f"[INFO] {dist}: {archivos_ok} de {num_files} archivos procesados, {n_puntos} puntos por archivo.")
    if archivos_ok == 0:
        sys.exit(1)

    # Metricas por punto N
    medianas_mean       = por_punto(mean_or_nan, medianas)
    medianas_exact_mean = [mean_or_nan(v) for v in medianas_exact]
    mape                = por_punto(mean_or_nan, err_abs)
    max_err             = por_punto(max_or_nan, err_abs)
    bias_std            = por_punto(mean_std, err_sig)
    bias                = {k: [b for b, s in v] for k, v in bias_std.items()}
    std                 = {k: [s for b, s in v] for k, v in bias_std.items()}
    rmspe               = por_punto(rmse, err_sig)
    norm_range          = por_punto(mean_or_nan, err_norm_range)
    norm_iqr            = por_punto(mean_or_nan, err_norm_iqr)
    rank_mean           = por_punto(mean_or_nan, err_rank)
    rank_max            = por_punto(max_or_nan, err_rank)

    figs_dir = dirs["figs"]
    os.makedirs(figs_dir, exist_ok=True)

    # Figura 1: evolucion de las medianas
    fig, ax = plt.subplots(figsize=(10, 5))
    trazar(ax, N_values, medianas_mean, "Median ")
    ax.plot(N_values, medianas_exact_mean, marker="x", markersize=3, label="Exact Median")
    ax.set_xlabel("Samples")
    ax.set_ylabel("Median value")
    ax.set_title(f"Median evolution vs N (averaged over {archivos_ok} realizations)")
    ax.grid(True, alpha=0.3)
    ax.legend()
    fig.tight_layout()
    fig.savefig(os.path.join(figs_dir, "1_median_evolution.png"), dpi=1200)

    # Figura 2: MAPE
    fig, ax = plt.subplots(figsize=(10, 5))
    trazar(ax, N_values, mape, "Relative error ")
    ax.set_xlabel("Samples")
    ax.set_ylabel("Relative error average |%|  (MAPE)")
    ax.set_title(f"Relative error percentage vs N (averaged over {archivos_ok} realizations)\n(N={NUM_CONJUNTOS})")
    ax.grid(True, alpha=0.3)
    ax.legend()
    fig.tight_layout()
    fig.savefig(os.path.join(figs_dir, "2_mape.png"), dpi=1200)

    # Figura 3: RMSPE
    fig, ax = plt.subplots(figsize=(10, 5))
    trazar(ax, N_values, rmspe, "RMSPE ")
    ax.set_xlabel("Samples")
    ax.set_ylabel("RMSPE (%)")
    ax.set_title(f"Relative error square root vs N\n(combine bias + variance, {archivos_ok} realizations)")
    ax.grid(True, alpha=0.3)
    ax.legend()
    fig.tight_layout()
    fig.savefig(os.path.join(figs_dir, "3_rmspe.png"), dpi=1200)

    # Figura 4: bias y desviacion estandar del error
    fig, (ax_bias, ax_std) = plt.subplots(2, 1, figsize=(10, 9), sharex=True)

    ax_bias.axhline(0, color="black", linewidth=0.8, alpha=0.5)
    trazar(ax_bias, N_values, bias, "Bias ")
    ax_bias.set_ylabel("Bias (average signed error, %)")
    ax_bias.set_title(f"Bias Decomposition / Error variance vs N ({archivos_ok} realizations)")
    ax_bias.grid(True, alpha=0.3)
    ax_bias.legend()

    trazar(ax_std, N_values, std, "Std ")
    ax_std.set_xlabel("Samples")
    ax_std.set_ylabel("Standard deviation of the error (%)")
    ax_std.grid(True, alpha=0.3)
    ax_std.legend()

    fig.tight_layout()
    fig.savefig(os.path.join(figs_dir, "4_bias_variance.png"), dpi=1200)

    # Figura 5: error normalizado por rango / IQR
    fig, (ax_range, ax_iqr) = plt.subplots(2, 1, figsize=(10, 9), sharex=True)

    trazar(ax_range, N_values, norm_range)
    ax_range.set_ylabel("Error / Range (%)")
    ax_range.set_title(f"Normalized error due to dispersion of the distribution vs N ({archivos_ok} realizations)")
    ax_range.grid(True, alpha=0.3)
    ax_range.legend()

    trazar(ax_iqr, N_values, norm_iqr)
    ax_iqr.set_xlabel("Samples")
    ax_iqr.set_ylabel("Error / IQR (%)")
    ax_iqr.grid(True, alpha=0.3)
    ax_iqr.legend()

    fig.tight_layout()
    fig.savefig(os.path.join(figs_dir, "5_dispersion_normalized_error.png"), dpi=1200)

    # Figura 6: error relativo maximo
    fig, ax = plt.subplots(figsize=(10, 5))
    trazar(ax, N_values, max_err, "Maximum error ")
    ax.set_xlabel("Samples")
    ax.set_ylabel("Relative error maximum |%|")
    ax.set_title(f"Relative error maximum (worst case) vs N (over {archivos_ok} realizations)\n(N={NUM_CONJUNTOS})")
    ax.grid(True, alpha=0.3)
    ax.legend()
    fig.tight_layout()
    fig.savefig(os.path.join(figs_dir, "6_maximum_relative_error.png"), dpi=1200)

    # Figura 7: error de rango normalizado medio
    fig, ax = plt.subplots(figsize=(10, 5))
    trazar(ax, N_values, rank_mean, "Rank error ")
    ax.set_xlabel("Samples")
    ax.set_ylabel("Mean normalized rank error |F(T) - 1/2| (%)")
    ax.set_title(f"Normalized rank error vs N (averaged over {archivos_ok} realizations)\n(N={NUM_CONJUNTOS})")
    ax.grid(True, alpha=0.3)
    ax.legend()
    fig.tight_layout()
    fig.savefig(os.path.join(figs_dir, "7_rank_error.png"), dpi=1200)

    # Figura 8: error de rango normalizado maximo
    fig, ax = plt.subplots(figsize=(10, 5))
    trazar(ax, N_values, rank_max, "Max. rank error ")
    ax.set_xlabel("Samples")
    ax.set_ylabel("Maximum normalized rank error (%)")
    ax.set_title(f"Normalized rank error, worst case vs N (over {archivos_ok} realizations)\n(N={NUM_CONJUNTOS})")
    ax.grid(True, alpha=0.3)
    ax.legend()
    fig.tight_layout()
    fig.savefig(os.path.join(figs_dir, "8_rank_error_max.png"), dpi=1200)

    # Tabla del paper: error de rango medio (%) en TABLA_N y cociente maximo/medio
    cols = [n for n in TABLA_N if n in N_values]
    print(f"\n[INFO] Error de rango medio (%) para la tabla del paper ({dist}), N = {cols}")
    for clave, etiqueta, _, _ in METODOS:
        valores = [rank_mean[clave][N_values.index(n)] for n in cols]
        print(f"  {etiqueta:12s} & " + " & ".join(f"{v:.3g}" for v in valores) + r" \\")
    print("[INFO] Cociente error de rango maximo / medio (todos los N):")
    for clave, etiqueta, _, _ in METODOS:
        cocientes = [mx / md for mx, md in zip(rank_max[clave], rank_mean[clave]) if md > 0]
        if cocientes:
            print(f"  {etiqueta:12s}: {min(cocientes):.1f} -- {max(cocientes):.1f}")

    reportar_peor_caso(err_abs, archivo_de, N_values)

    print(f"\n[INFO] Figuras guardadas en {figs_dir}")
    plt.show()


if __name__ == "__main__":
    main()
