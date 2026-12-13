# SME-P2

**Streaming median estimation on FPGAs with an interleaved P² core and a
BRAM-based bucket histogram.**

> [!IMPORTANT]
> **This is a preliminary repository.** It contains a selection of the main
> source code of the paper *Streaming Median Estimation on FPGAs with
> Interleaved P² and Bucket Histograms*, not the complete project.
>
> **Reviewers of the paper:** you can request access to the full repository
> by e-mailing the authors at the addresses given in the paper.

## Overview

Computing the median of a data stream exactly requires storing the
observations, which is impractical in fixed-resource hardware. This
repository contains two streaming median estimators for FPGAs, both of which
accept one sample per clock cycle:

- **Interleaved P² core.** A hardware implementation of the P² algorithm of
  Jain and Chlamtac [1], which tracks the median with five markers and
  constant memory, without storing the samples. It never stalls the input,
  returns the final estimate 17 cycles after the last sample and can also
  emit a running estimate every *C* samples.
- **Bucket-histogram estimator.** A histogram of 2^*b* buckets, indexed by
  the *b* most significant bits of each sample, whose counters reside in a
  BRAM. It uses no DSP slices, but its accuracy is limited by the bucket
  width, and each query blocks the input while the buckets are scanned.

The repository also includes the C reference models of both estimators and
the Python flow used to evaluate their accuracy.

## How it works

### P² core

- The first five samples are sorted with a nine-comparator sorting network to
  initialize the markers.
- The three interior markers are updated in parallel with the
  piecewise-parabolic formula of P², with the linear fallback when the
  result is not monotonic.
- Divisions are replaced by multiplications with the reciprocal of each
  normalized denominator, *D* = *m*·2^*e*: a leading-zero counter and a shifter
  address a 1024 × 12-bit ROM that holds 1/*m*, and the factor 2^−*e* is
  applied as a right shift with rounding. The pipeline needs no dividers.
- Because each update depends on the previous state of the markers and the
  update loop takes nine cycles, the design circulates **nine independent P²
  estimations** through the same datapath, with the samples assigned
  round-robin, so that a new sample can enter every cycle. The output is the
  mean of their nine median markers. Nine, rather than eight, avoids aliasing
  with periodic patterns whose period is a power of two (multiplexed channels,
  frame headers, time-interleaved ADCs).
- The marker heights carry 8 fractional bits, and the position counters
  18 bits, which supports streams of up to about 2.3 million samples. The
  sample width is a single parameter (`DATA_WIDTH`, 16 or 32 bits).

### Bucket estimator

- The counters are stored in a simple dual-port BRAM of 2^*b* words of
  36 bits and updated by a four-stage read–modify–write pipeline that
  forwards the two most recent writes, so the counts are exact for any
  arrival pattern.
- On a query, an FSM reads one bucket per cycle until the running sum reaches
  ⌊*n*/2⌋ and returns the midpoint of that bucket, *k* + 6 cycles after the
  last sample (at most 2^*b* + 5). The ready signal is deasserted during the
  scan, so the source must hold its samples (e.g., AXI-Stream backpressure).
- A cumulative mode keeps the histogram between queries; a windowed mode
  clears each bucket as it is scanned.

## Results

Post-implementation results on an AMD Kria KR260 (XCK26, Vivado 2025.1):

| Design | Clock | LUTs | FFs | DSPs | BRAM tiles |
|---|---|---|---|---|---|
| P², 16-bit samples | 200 MHz | 2329 | 2642 | 27 | 2.5 |
| P², 32-bit samples | 150 MHz | 7884 | 5971 | 45 | 2.5 |
| Bucket, 256 buckets (*b* = 8) | 200 MHz | 315 | 226 | 0 | 0.5 |
| Bucket, 512 buckets (*b* = 9) | 200 MHz | 296 | 248 | 0 | 0.5 |

Accuracy is measured with the normalized rank error |*F*(*T*) − ½|, i.e.,
the fraction of the samples between the returned estimate *T* and the
median, over 100 realizations of four 16-bit input distributions. The P²
error keeps decreasing with the stream length, down to 0.032–0.037 % at
*n* = 65536, whereas the bucket error saturates at a floor set by the
position of the median in the bucket grid: up to 1.9 % with 256 buckets and
0.64 % with 512 for the tested distributions.

## Repository contents

```text
.
├── rtl/            Verilog: P² core (top: p2_fsm_top.v), bucket estimator, reciprocal ROM
├── sim/            Verilog testbenches
├── p2_lib/         P² reference model in C (double precision)
├── median_lib/     exact and bucket medians in C
├── C_impl/         program that runs every estimator on one stimulus file
└── python/         stimulus generation, ROM generation, evaluation and plots
```

The top-level module of the P² core is `rtl/p2_fsm_top.v`, and that of the
bucket estimator is `rtl/median_buck_windowed.v`. Comments in the source
files are written in Spanish.

## Evaluation flow at a glance

1. `python/tb_arch_gen.py` generates the stimulus files of a distribution,
   one file per realization.
2. The Verilog testbenches run both designs in the Vivado simulator (xsim)
   and write the estimates at every checkpoint of the stream. The bucket
   testbench simulates the 256- and 512-bucket instances on the same stream.
3. `python/test_vivado_new.py --dist <name> [--num-files 100] [--bits 16|32]`
   runs the C reference models on the same stimuli, computes the normalized
   rank error of every estimator, hardware and software, against the samples
   seen so far, and plots its mean and maximum over the realizations,
   together with the evolution of the median and auxiliary relative-error
   metrics.

Requirements: AMD Vivado (simulator), `gcc`, Python 3 with `numpy` and
`matplotlib`.

## Citing

```bibtex
@inproceedings{rubino_sme_p2,
  author    = {Rubi{\~n}o, Renzo and Sutter, Gustavo},
  title     = {Streaming Median Estimation on {FPGAs} with Interleaved {$P^2$} and Bucket Histograms},
  booktitle = {to be define},
  year      = {to be define}
}
```

## References

[1] R. Jain and I. Chlamtac, "The P² algorithm for dynamic calculation of
quantiles and histograms without storing observations," *Communications of
the ACM*, vol. 28, no. 10, pp. 1076–1085, 1985.

## License

Released under the [GNU General Public License v3.0](LICENSE).

Copyright (c) 2026 Renzo Rubiño and Gustavo Sutter

## Contact

- Renzo Rubiño — renzo.rubinno@estudiante.uam.es
- Gustavo Sutter — gustavo.sutter@uam.es

High Performance Computing and Networking Research Group (HPCN), Escuela
Politécnica Superior, Universidad Autónoma de Madrid, and Electra Computing
and Electronic Engineering S.L., Madrid, Spain.
