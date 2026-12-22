# ledgr-bench

Peer comparisons for [ledgr](https://github.com/blechturm/ledgr), an R package
for deterministic, snapshot-backed backtesting.

This repository measures ledgr against other backtesting engines on
synthetic workloads: first whether the engines produce the same decisions,
trades and balances, then how long each takes. It installs ledgr at a tag
or commit and uses only ledgr's public API.

## Status

Under construction. **No result here is a public performance claim.** A
claim needs the complete suite and a reproducible report, both accepted
under ledgr's [peer benchmark design](https://github.com/blechturm/ledgr/blob/release/v0.3.0/inst/design/rfc/rfc_peer_benchmark_suite_v0_2_3_synthesis.md).

The first slice compares ledgr with
[PMwR](https://cran.r-project.org/package=PMwR) on four synthetic workloads,
with cold and warm clocks. It is recorded evidence for ledgr v0.3.0 and not
a release gate. See ledgr's
[macro plan revision 35](https://github.com/blechturm/ledgr/blob/release/v0.3.0/inst/design/ledgr_v0_2_3_spec_packet/macro_plan.md#revision-35).

The peer is PMwR 1.3-1. On all four workloads ledgr and PMwR 1.3-1 make the
same executable decisions and the same trades at the same prices, and hold
the same positions and balances within the plan's bounds
(`records/20261222-pmwr131-*`). PMwR 1.3-0 reported close prices in its
transaction journal although it executed at the open; its records here
(`records/20261222-pmwr-*`) therefore agree on everything but journal prices.
No timing of the pair is published yet.

The other peers in the accepted design (quantstrat, backtrader, bt,
zipline-reloaded, PyBroker), the remaining lanes and the report follow
ledgr v0.3.0.

## Run it

Everything runs inside one container image, so the only requirement is
Docker. Build the image from this folder, then qualify ledgr at any tag,
branch or commit against PMwR:

```
docker build -t ledgr-bench docker
docker run --rm -v "$PWD:/bench" ledgr-bench \
  Rscript /bench/bench.R qualify --ledgr=release/v0.3.0 --workload=12x90
```

The run resolves the name to a commit, builds that ledgr inside the
container, runs both engines on the committed input file, and writes a
record under `records/`. Qualification checks agreement and never times.
An engine's results are stored once and reused while nothing that decides
them has changed, so a new ledgr commit reruns ledgr only.
[DESIGN.md](DESIGN.md) states what a record promises and
[suite/plan_pmwr_slice.md](suite/plan_pmwr_slice.md) is the plan the runs
follow.

To replay a committed record:

```
docker run --rm -v "$PWD:/bench:ro" ledgr-bench \
  Rscript /bench/bench.R reproduce --record=/bench/records/20261222-pmwr131-12x90-qualify-1
```

The replay needs the image the record was made in, which is the image this
commit builds for the `20261222-pmwr131-*` records. It fetches the harness
and ledgr at the commits the record's manifest names, checks the harness
files against the hashes in the manifest, runs both engines again and
compares the outputs with the record. On the CPU the record names they must be identical; on another CPU
decisions, fills and holdings must be identical and prices and balances
within the plan's bounds. CI does this on every push.

Timed runs use `bench.R measure` with the same arguments, one or more
workloads and `--run=development --records=<a folder outside this one>`. It
needs a stored qualification of the same engines, times each engine in five
fresh processes, and refuses a process that did not do the planned work or
whose results differ from the qualified ones. `--run=release` is for the one
published run per ledgr release. No release record exists yet.

## What is here

This repository starts from the history of `dev/bench/peer_benchmark` in
the ledgr repository (99 commits, 2026-05-31 to 2026-12-20). Paths and
commands in that history are relative to the ledgr package root.

- `bench.R`: the entry point.
- `docker/`: the image recipe and the lock file of every package installed
  on top of the base image.
- `inputs/`: the input files, their hashes and how each was made. The three
  large ones are not committed: a run makes them again from the recorded
  recipe and refuses a file that does not match its committed hash.
- `suite/`: the harness. The ledgr and PMwR path runs on the current public
  ledgr API; the other peers' adapters are still the October ones.
- `records/`: the folders named `20261222-pmwr131-*` are the current
  qualifications, made with this harness. `20261222-pmwr-*` are the same
  against PMwR 1.3-0, in the previous image. Everything older, and
  `reports/`, was measured in October on earlier ledgr builds and is
  history; it does not qualify current ledgr.
- `dense/`: a historical copy. ledgr's dense oracle is owned and maintained
  in the ledgr repository.
- `peer_benchmark.R`, `python/`, `run_record.ps1`: the legacy peer driver,
  kept until its retirement is reviewed.
- [HISTORY.md](HISTORY.md): the former README, with the legacy driver's
  release records.

## Licence

MIT. See [LICENSE](LICENSE).
