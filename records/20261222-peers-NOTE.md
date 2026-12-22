# The qualification records of 2026-12-22 for all peers

Not current. These records were made before the peer-admission review
corrected four adapters. The records that replace them are described in
`records/20261222-admitted-NOTE.md`.

The forty folders `20261222-peers-<peer>-<workload>-1` are the untimed
qualification of ledgr `f40f158e` against each of eight peers on five
workloads, in the image built from `docker/` at harness commit `3768e5f`.

| Peer | 12x90 | 10x7200 | 1166x252 | 12x90_N100 | 20x23400 |
| --- | --- | --- | --- | --- | --- |
| PMwR 1.3-1 | same trades and balances | same trades and balances | same trades and balances | same trades and balances | same trades and balances |
| quantstrat 0.25 | same trades and balances | same trades and balances | same trades and balances | same trades and balances | same trades and balances |
| backtrader 1.9.78.123 | same trades and balances | same trades and balances | same trades and balances | same trades and balances | same trades and balances |
| vectorbt 1.2.2 | same trades and balances | same trades and balances | same trades and balances | same trades and balances | same trades and balances |
| ml4t-backtest 0.2.2 | same trades and balances | same trades and balances | same trades and balances | same trades and balances | same trades and balances |
| PyBroker 2.0.4 | same decisions only | same decisions only | same decisions only | same decisions only | same decisions only |
| bt 1.4.1 | same decisions only | same decisions only | same decisions only | same decisions only | same decisions only |
| zipline-reloaded 3.2.1 | classified residual | did not complete | classified residual | classified residual | did not complete |

- PyBroker lists the fills of one bar in another order than ledgr; its
  prices, quantities, holdings and balances agree.
- bt trades at the close it decides on, so its fills fall on other sessions.
- zipline's averages differ beyond the bound, because its data bundle rounds
  prices. On 10x7200 and 20x23400 its run stops while building the bundle:
  the adapter's calendar does not cover those sessions. The adapter is the
  October one and was not changed.

Each record's `comparison.csv` has the figures and its `manifest.json` the
versions. The label covers averages at the sampled pulses and decisions
through the second-to-last pulse, as the plan says.

Most engine results were computed in an earlier, stopped run and reused
here; `records/20261222-qualify-1-STOPPED.md` explains that run.

For 10x7200, 1166x252 and 20x23400 the engines' output tables are too large
to commit. Those records keep the hashes of each engine's results and
decisions, and a replay with equal hashes is exact.
