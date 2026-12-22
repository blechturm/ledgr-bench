# The stopped qualification run of 2026-12-22

The fifteen folders `20261222-<peer>-<workload>-qualify-1` for quantstrat,
backtrader, bt, PyBroker, vectorbt, zipline and ml4t-backtest are what a
first run of all peers left behind before it was stopped. They have no
manifest and are not records.

What went wrong was the harness, not an engine. `bench.R` still looked for
the plan under its old file name when it wrote a manifest, so every run
ended there, after both engines had finished. The run was stopped during
quantstrat on 1166x252, which therefore did not finish. PMwR was not run at
all: its record names collided with the PMwR 1.3-0 records.

The folders are kept because the engines' results from those runs are in
the result store and are reused: the records named `20261222-peers-*` say
`computed_for` one of these folders for each engine they reused. Nothing
was chosen from the stopped run; it had no result to choose from.
