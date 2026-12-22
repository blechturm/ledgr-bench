# Not yet replayable by others

Two things this record depends on are too large to commit and are not
published yet:

- the input file, named by its hash in `inputs/SHA256SUMS`;
- each engine's output files (`ledgr/*.rds`, `pmwr/*.rds`), named by their
  hashes under `payloads` in `manifest.json`.

Until both are attached to a release of this repository, `bench.R reproduce`
cannot replay this record outside the machine that made it.
