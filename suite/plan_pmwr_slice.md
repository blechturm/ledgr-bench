# Plan: ledgr against PMwR, first slice

Committed before any recorded comparative run, as rule 1 of
[DESIGN.md](../DESIGN.md) requires. A later change to this file records its
reason and invalidates the qualifications it touches.

Disclosure: before this plan was committed, the ported adapters were run on
12x90 in a throwaway container to make them work. Those runs showed 109
fills in both engines and the same journal-price difference as October.
Nothing below was chosen from them: the strategy, bounds, clocks and labels
are the October ones, unchanged.

## Engines

- **ledgr**, at the commit each record names, through its installed public
  API: `ledgr_snapshot_from_csv()`, `ledgr_experiment()`, `ledgr_run()` and
  `ledgr_results()`. Adapter: `suite/ledgr.R`.
- **PMwR 1.3-0**, from the image's dated CRAN snapshot, through `btest()`
  with an OHLC list, `lag = 1`, `trade.at.open = TRUE`, `b = 1`, `tc = 0`,
  `final.position = FALSE`, and `journal()`. Adapter: `suite/r_peers/pmwr.R`,
  unchanged from October. Workflow source:
  https://search.r-project.org/CRAN/refmans/PMwR/html/btest.html

Environment: `docker/Dockerfile` with `docker/packages.lock.csv`.

## Workloads and inputs

| Workload | Input file | Runs per arm |
| --- | --- | --- |
| 12x90 (qualification only) | `inputs/12x90.csv` | 1 |
| 10x7200 | `inputs/10x7200.csv` | 1 |
| 1166x252 | `inputs/1166x252.csv` | 1 |
| 20x23400 | `inputs/20x23400.csv` | 1 |
| 12x90_N100 | `inputs/12x90.csv` | 100 |

Inputs are files with committed SHA-256 hashes, made once by
`suite/geometry.R` (unchanged) from ledgr's public simulator with seed
20260530. The three scaling files repair the low, transform prices to
`100 + log(price)` and round to eight decimals; 20x23400 carries 60 synthetic
390-minute sessions, 14:31 to 21:00 UTC. They are new files made by the
October recipe, not the October files.

## Strategy

SMA5 and SMA10 of closes, each engine's own computation. Start flat with
USD 10,000,000, zero costs, no risk rules, target quantity zero or one per
instrument. The first pulse with both averages seeds state without trading.
After that, enter on a change from fast <= slow to fast > slow and exit on
the reverse. Unknown averages hold. A decision at a close fills at the next
input open. The final pulse's decision has no fill, and nothing is
liquidated.

## What is compared

Per engine, from its own outputs: fills (time, instrument, signed quantity,
price, fee), cash and equity at every pulse, and holdings at every pulse for
every instrument. Qualification also reads each engine's averages and its
decision targets.

Two adapter projections are disclosed, because ledgr has no table for them:

- ledgr's holdings per pulse are the running sum of its own fills on its own
  equity pulses. This work is inside ledgr's clocks.
- ledgr's averages per pulse are read with `ledgr_pulse_snapshot()`, one
  pulse at a time, and its decision targets from
  `ledgr_results(bt, "diagnostics")`. Qualification only; never timed.

Correction, 2026-12-22, accepted by the maintainer before any run on the
three large inputs: averages are compared at a fixed sample of pulses, not
at all of them. Reading one pulse takes ledgr 0.3 to 1 second, so all pulses
of 20x23400 would take over three hours per run. The sample is every pulse
up to 200 pulses; beyond that the first 20 pulses, the last, and 180 spaced
evenly between (`suite_sample` in `suite/ledgr.R`). It depends on the pulse
count only. Decision targets, fills, holdings, cash and equity are still
compared at every pulse. Averages and targets are read in one run per
engine process, the cold arm's last, not in every run. 12x90 has 90 pulses
and is still compared in full; its two records stand.

## Bounds

Fixed in `suite/records.R` (`suite_compare`), unchanged from October.
With `u = 2^-53` and `gamma(k) = k*u / (1 - k*u)`, two numbers agree when
`abs(a - b) <= A + 8*u*max(abs(a), abs(b))`.

- Keys, masks, decisions, quantities and holdings: exact. Fees: exactly zero.
- Prices: `A = 8*u`.
- Averages: `A = gamma(8*S + 64) * max(1, max(abs(close)))`, `S` = pulses.
- Cash and equity: `A = gamma(8*F + 8*H + 64) * (initial cash + sum of
  absolute fill notionals + fees + largest held value)`, `F` = fills, `H` =
  most instruments held at once.

No wider bound, percentage tolerance or exclusion of near ties.

## Labels

- **Same trades and balances:** averages, decisions, fill order, quantities,
  prices, holdings and balances all agree. Only this label admits a ratio.
- **Same decisions only:** averages and decisions agree; something later
  differs. Absolute clocks are shown side by side, with no ratio.
- **Classified residual:** averages or decisions differ.

PMwR 1.3-0 is expected to be "same decisions only": with
`trade.at.open = TRUE` it fills at the open but its journal reports closes.
Its prices are kept as reported.

Each engine's second run in the same process must reproduce its first
exactly. A deliberately changed fill must be detected.

## Clocks

- **Cold:** from process launch through import, input reading, preparation,
  and one run (100 for N100) with fills, cash, holdings and equity in memory.
- **Warm:** another run (100 for N100) in the same process on the prepared
  input, with a new experiment, a new ledgr run ID, and the same outputs.
  Indicators are recomputed.
- Five fresh processes per engine and workload, each engine in its own
  block. An engine is timed once per identity (see "Compute once" in
  [DESIGN.md](../DESIGN.md)) and not again for a later ledgr commit.
- Report median, minimum and maximum. Tracing and checks are outside clocks.
- ledgr keeps its default DuckDB threads; math libraries run single-threaded
  (`OMP_NUM_THREADS=1`, `OPENBLAS_NUM_THREADS=1`, `MKL_NUM_THREADS=1`);
  `TZ=UTC`. The CPUs and memory given to the container are recorded.

Timed runs need a completed qualification for the same workload, inputs,
ledgr commit, engine files and image.

Correction, 2026-12-22, before any timed run and at the maintainer's
direction: engines are no longer run again when nothing that decides their
output has changed. Two rules changed. Repetitions no longer alternate which
engine runs first, because a peer timed earlier is not timed again beside a
new ledgr commit; clocks from different sessions carry their date and host.
And a qualification is tied to the files that run an engine, not to the
harness commit, so an unrelated edit does not force a rerun. This touches no
existing qualification: the two 12x90 records stand.

## Memory

Measured per engine process tree, separating cold preparation, warm
execution and the retained baseline. The sampler is qualified before the
first timed record, and this section is completed then.

## Limits

- 20 minutes per attempt. An attempt over the limit is stopped and kept as
  censored.
- 180 minutes in total for the slice's timed runs.
- No retry for a better number, no outlier removal. Failed, censored and
  unrun attempts stay in the record.

## Findings for ledgr, from the port

- ledgr has no public per-pulse holdings table.
- ledgr has no public bulk reader of feature values per pulse.
- The October adapter read the retired `ctx$vec` accessor and queried store
  tables directly; both are replaced by public surfaces.
