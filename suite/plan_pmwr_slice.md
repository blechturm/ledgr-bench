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
- **PMwR 1.3-1**, pinned by name and hash in the image, through `btest()`
  with an OHLC list, `lag = 1`, `trade.at.open = TRUE`, `b = 1`, `tc = 0`,
  `final.position = FALSE`, and `journal()`. Adapter: `suite/r_peers/pmwr.R`,
  unchanged from October. Workflow source:
  https://search.r-project.org/CRAN/refmans/PMwR/html/btest.html

Correction, 2026-12-22, at the maintainer's direction and before any release
timing: the peer is PMwR 1.3-1 (CRAN, 2026-11-19), not 1.3-0. Its release
notes say 1.3-0 reported close prices in the journal despite
`trade.at.open`, which is the difference the 1.3-0 qualifications recorded.
Nothing is inherited from 1.3-0: every workload is qualified again, and the
label each gets is what that qualification shows. The 1.3-0 records stay as
records of 1.3-0. Every other package stays on the image's 2026-10-28
snapshot.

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

Correction, 2026-12-22, after the round 3 review, wording only: decisions
are compared through the second-to-last pulse, as in October and in ledgr's
accepted text. The last pulse's decision has no fill, and PMwR does not
state it. "Same decisions" therefore means every decision that could be
executed, not the last one.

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

PMwR 1.3-0 was "same decisions only": with `trade.at.open = TRUE` it filled
at the open but its journal reported closes. No label is expected of 1.3-1
in advance. A peer's prices are kept as it reports them.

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
- Report median, minimum and maximum. Clocks are read to one millisecond.
- Between an arm's start and finish there is only the engine's runs with
  their outputs in memory. Tracing, checks, lifecycle reads and every file
  written are outside. Corrected 2026-12-22 after the round 3 review, before
  any timed run of the slice: the October worker checked each run, read
  ledgr's run record and wrote a progress line inside the clock. The cost is
  that a censored 100-run arm no longer says how many runs it finished.
- Order: workloads as listed above; within each, PMwR's five processes, then
  ledgr's.
- Every timed process must have done the planned work: its files carry the
  token its launcher gave it, and they show the planned number of fresh runs
  in each arm, each finished, none counted twice, with results that hash to
  the qualified ones. Otherwise the engine's block is invalid.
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

Completed 2026-12-22, before any timed record.

Each engine process reads its own resident memory from the Linux kernel at
every phase boundary (`suite/memory.R`): resident memory at the end of the
phase (`VmRSS`), and the kernel's peak since the phase began (`VmHWM`, reset
at each boundary). These are the kernel's accounting figures, not samples;
the kernel updates them lazily and documents them as approximate. Reported
per engine and workload as medians over the five runs:

- cold preparation: the peak during `preparation`;
- cold execution: the peak during `cold`;
- retained baseline: resident memory at the end of `retained`;
- warm execution: the peak during `warm`.

Every phase of every run is kept in the record. Limits of the reading:

- It is Linux resident memory of one process. It is not the Windows
  private-bytes figure of the October records, and the two are never
  compared.
- It covers the engine process only. A run in which the engine has a live
  child process at a phase boundary is refused. A child that starts and ends
  inside one phase is not seen.
- Four readings fall inside the cold clock and none inside the warm clock.
  One took about 0.14 ms in a container with no other process; it grows with
  the number of processes visible to the engine.
- A kernel that cannot reset the peak stops the run.

`suite/memory_check.R` qualifies the reading: it must report a 400 MB vector
as 390 to 420 MB, show that the old peak remains without a reset and is gone
after one, and see a child process. Every timing run executes it first, on
its own host, and keeps the result in its record.

## Limits

- 20 minutes per attempt. An attempt over the limit is stopped and kept as
  censored, and the rest of that engine's runs on that workload are kept as
  unrun. Clocks of the runs that did finish are kept and never summarised.
- 180 minutes in total for the slice's timed runs. An attempt gets its 20
  minutes or what is left of the 180, whichever is less. A release run is
  one window: it names its release and there is one per release.
- No retry for a better number, no outlier removal. Failed, censored and
  unrun attempts stay in the record. In a release run, a block that was
  started once is not timed again without a stated correction.
- Qualification is untimed and has its own limit: two hours per engine,
  after which it has failed.
- 12x90 is never timed in a release run.

## Findings for ledgr, from the port

- ledgr has no public per-pulse holdings table.
- ledgr has no public bulk reader of feature values per pulse.
- The October adapter read the retired `ctx$vec` accessor and queried store
  tables directly; both are replaced by public surfaces.
