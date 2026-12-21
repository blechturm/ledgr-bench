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
with cold and warm clocks side by side. It is recorded evidence for
ledgr v0.3.0 and not a release gate. PMwR 1.3-0's transaction journal
reports close prices although it executes at the open, so its rows agree
with ledgr on decisions, quantities, holdings and balances but not on
journal prices. They give no comparable ratio. See ledgr's
[macro plan revision 35](https://github.com/blechturm/ledgr/blob/release/v0.3.0/inst/design/ledgr_v0_2_3_spec_packet/macro_plan.md#revision-35).

The other peers in the accepted design (quantstrat, backtrader, bt,
zipline-reloaded, PyBroker), the remaining lanes and the report follow
ledgr v0.3.0.

## What is here

This repository starts from the history of `dev/bench/peer_benchmark` in
the ledgr repository (99 commits, 2026-05-31 to 2026-12-20). Paths and
commands in that history are relative to the ledgr package root.

- `suite/`: the fresh peer harness and its protocol. Being ported to the
  current public ledgr API.
- `records/` and `reports/`: historical records and rendered reports,
  measured on earlier ledgr builds. They do not qualify current ledgr.
- `dense/`: a historical copy. ledgr's dense oracle is owned and maintained
  in the ledgr repository.
- `peer_benchmark.R`, `python/`, `run_record.ps1`: the legacy peer driver,
  kept until its retirement is reviewed.
- [HISTORY.md](HISTORY.md): the former README, with the legacy driver's
  release records.

## Licence

MIT. See [LICENSE](LICENSE).
