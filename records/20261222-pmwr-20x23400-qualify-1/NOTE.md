# What this record leaves out

Two things are too large to commit:

- The input file. A replay makes it again from the recipe and producer in
  `inputs/20x23400.producer.json` and refuses it unless it hashes to the
  value in `inputs/SHA256SUMS`.
- Each engine's output files (`ledgr/*.rds`, `pmwr/*.rds`). The record keeps
  the hash of each engine's results under `result.controls` in
  `manifest.json`. A replay with equal hashes is exact. A replay with unequal
  hashes fails, because without the outputs the difference cannot be checked
  against the plan's bounds.
