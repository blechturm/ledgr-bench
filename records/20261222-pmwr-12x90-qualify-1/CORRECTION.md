# Correction

Two fields of `manifest.json` in this record are wrong. The record is kept
unchanged; `20261222-pmwr-12x90-qualify-2` repeats the run with the fixed
script.

- `cpu.logical_cpus` says 1. The container had 24. The script asked `nproc`,
  which answers 1 when `OMP_NUM_THREADS=1` is set.
- `peers.PMwR` says "1.3.0". The installed version is 1.3-0, as
  `packages.csv` in this record shows.

Neither field affects the comparison or its label.
