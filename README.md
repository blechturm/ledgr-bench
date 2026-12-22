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

ledgr is compared with eight engines on five synthetic workloads and a
small check workload, with one strategy, a moving-average crossover. The
peers are [PMwR](https://cran.r-project.org/package=PMwR) and quantstrat in
R, and backtrader, bt, PyBroker, vectorbt, zipline-reloaded and
ml4t-backtest in Python. Two more rows are ledgr itself: its release v0.2.2,
from before the core was rewritten, and its in-memory sweep, which keeps
less than a run. [suite/plan.md](suite/plan.md) gives the versions and
workflows.

What exists so far is agreement, not speed.
[records/20261222-rows-NOTE.md](records/20261222-rows-NOTE.md) has
the table: on every workload PMwR, quantstrat, backtrader, vectorbt,
ml4t-backtest and ledgr v0.2.2 make the same executable decisions and the
same trades at the same prices as ledgr, and hold the same positions and
balances within the plan's bounds. PyBroker and bt agree on decisions only,
and zipline does not agree; the note says why. The sweep keeps only equity
and closed trades, and both match the run's. No timing is published yet.

The comparison with PMwR began as recorded evidence for ledgr v0.3.0; see
ledgr's
[macro plan revision 35](https://github.com/blechturm/ledgr/blob/release/v0.3.0/inst/design/ledgr_v0_2_3_spec_packet/macro_plan.md#revision-35).

## Run it

Everything runs inside one container image, so the only requirement is
Docker. Build the image from this folder, then qualify ledgr at any tag,
branch or commit against a peer; without `--peer` it is PMwR:

```
docker build -t ledgr-bench docker
docker run --rm -v "$PWD:/bench" ledgr-bench \
  Rscript /bench/bench.R qualify --ledgr=release/v0.3.0 --workload=12x90 --peer=backtrader
```

The run resolves the name to a commit, builds that ledgr inside the
container, runs both engines on the committed input file, and writes a
record under `records/`. Qualification checks agreement and never times.
An engine's results are stored once and reused while nothing that decides
them has changed, so a new ledgr commit reruns ledgr only.
[DESIGN.md](DESIGN.md) states what a record promises and
[suite/plan.md](suite/plan.md) is the plan the runs
follow.

To replay a committed record:

```
docker run --rm -v "$PWD:/bench:ro" ledgr-bench \
  Rscript /bench/bench.R reproduce --record=/bench/records/20261222-rows-pmwr-12x90-1
```

The replay needs the image the record was made in, which is the image this
commit builds for the `20261222-rows-*` records. It fetches the harness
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
- `suite/`: the harness. ledgr runs through its current public API. The
  peers' adapters are the October ones, except ml4t-backtest's, which is
  new, and four that were corrected after review; the plan states each
  correction. The other October scripts in `suite/` and `dense/` are
  history and are not used by `bench.R`.
- `records/`: the folders named `20261222-rows-*` are the current
  qualifications, made in the image this commit builds; where a row has a
  record ending in `-2`, that one is current.
  `20261222-admitted-*` are the eight peers on five workloads before the two
  ledgr rows and 500x1260 were added, and `20261222-peers-*` the same before
  four adapters were corrected.
  `20261222-pmwr131-*` and `20261222-pmwr-*` are earlier ones against PMwR
  1.3-1 and 1.3-0, each in the image of its time. Everything older, and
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
