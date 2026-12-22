# The qualification records of 2026-12-22 after the peer-admission review

Not current. The `20261222-rows-*` records replace these; see
`20261222-rows-NOTE.md`. They were made at harness commit `4931bda`, after
two ledgr rows and the workload 500x1260 were added.

The forty folders `20261222-admitted-<peer>-<workload>-1` are the untimed
qualification of ledgr `f40f158e` against each of eight peers on five
workloads, at harness commit `6d4dd65`, in the image built from `docker/`
at that commit. They replace the forty `20261222-peers-*` records, which
were made before the review's corrections to the quantstrat, bt, PyBroker
and zipline adapters (`suite/plan.md` states them). The earlier records are
kept and are not current.

| Peer | 12x90 | 10x7200 | 1166x252 | 12x90_N100 | 20x23400 |
| --- | --- | --- | --- | --- | --- |
| PMwR 1.3-1 | same trades and balances | same trades and balances | same trades and balances | same trades and balances | same trades and balances |
| quantstrat 0.25 | same trades and balances | same trades and balances | same trades and balances | same trades and balances | same trades and balances |
| backtrader 1.9.78.123 | same trades and balances | same trades and balances | same trades and balances | same trades and balances | same trades and balances |
| vectorbt 1.2.2 | same trades and balances | same trades and balances | same trades and balances | same trades and balances | same trades and balances |
| ml4t-backtest 0.2.2 | same trades and balances | same trades and balances | same trades and balances | same trades and balances | same trades and balances |
| PyBroker 2.0.4 | same decisions only | same decisions only | same decisions only | same decisions only | same decisions only |
| bt 1.4.1 | same decisions only | same decisions only | same decisions only | same decisions only | same decisions only |
| zipline-reloaded 3.2.1 | classified residual | classified residual | classified residual | classified residual | classified residual |

- No label changed for a peer whose adapter was corrected: running quietly
  and reading less history changed no result.
- PyBroker lists the fills of one bar in another order than ledgr; its
  prices, quantities, holdings and balances agree.
- bt trades at the close it decides on, so its fills fall on other sessions.
- zipline now completes every workload. Its averages differ beyond the
  bound everywhere, because its data bundle rounds prices. On 12x90 its
  decisions, fill order, quantities and holdings still agree with ledgr's;
  on 10x7200, 1166x252 and 20x23400 the rounding also changes decisions.
  It has no ratio on any workload.

Each record's `comparison.csv` has the figures and its `manifest.json` the
versions. The label covers averages at the sampled pulses and decisions
through the second-to-last pulse, as the plan says.

Nothing was reused from an earlier run, because the corrections changed
every identity. Each peer's result was computed for its record. ledgr's
result was computed once per workload, for the first record of that
workload, and reused by the other seven; each manifest says which.

For 10x7200, 1166x252 and 20x23400 the engines' output tables are too large
to commit. Those records keep the hashes of each engine's results and
decisions, and a replay with equal hashes is exact.
