# Plan: ledgr against its peers

Committed before any recorded comparative run, as rule 1 of
[DESIGN.md](../DESIGN.md) requires. A later change to this file records its
reason and invalidates the qualifications it touches. Until 2026-12-22 this
file was `suite/plan_pmwr_slice.md` and named PMwR alone; records made then
cite it under that name.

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

### Seven more peers, admitted 2026-12-22

At the maintainer's direction. Each is pinned by version and hash in the
image and runs the same strategy through its own documented workflow. The
adapters are the October ones, except ml4t-backtest's, which is new, and
four that were corrected on the same day, as stated below. A peer's outputs
are kept as it reports them.

| Peer | Version | Workflow | Adapter |
| --- | --- | --- | --- |
| quantstrat | 0.25, GitHub commit `1114e4a1`, with blotter `dddb448f` and FinancialInstrument `98bcf09f` | `strategy`, `add.indicator`, `add.signal`, `add.rule`, `applyStrategy`; `ruleSignal` with `prefer = "Open"`. Cash is the account's `End.Eq` minus the portfolio's `Net.Value`. | `suite/r_peers/quantstrat.R` |
| backtrader | 1.9.78.123 | Its own SMA indicators, `Strategy.next`, `order_target_size` market orders, the broker's own notifications. | `suite/python/backtrader.py` |
| bt | 1.4.1 | `Algo`, `Strategy`, `Backtest`; `Security.transact` for share quantities. It trades at the close it decides on. | `suite/python/bt.py` |
| PyBroker | 2.0.4 | `Strategy.add_execution` with `buy_delay = 1`, `sell_delay = 1`, `PriceType.OPEN`, unrounded prices. | `suite/python/pybroker.py` |
| vectorbt | 1.2.2 | `MA.run` for the averages, `Portfolio.from_signals` with close signals shifted one bar and open prices; Numba engine. | `suite/python/vectorbt.py` |
| zipline-reloaded | 3.2.1 | A data bundle, `history`, `order_target`, on a synthetic weekday calendar. Its bundle rounds prices and it fills an order at the close of the next bar: the next session's in daily mode, the next minute bar's in minute mode. | `suite/python/zipline.py` |
| ml4t-backtest | 0.2.2 | `DataFeed`, `Strategy.on_data`, `Broker.buy` and `close_position`, `Engine.run`, at its defaults: next-bar open, whole shares, no costs. The strategy averages each asset's last ten closes itself, inside every run. | `suite/python/ml4t.py` |

Workflow sources:
[quantstrat](https://github.com/braverock/quantstrat/blob/1114e4a1a8a3b68d2fb7a62b52d743cbc5e4b39f/README.md),
[backtrader](https://www.backtrader.com/docu/order-creation-execution/order-creation-execution/),
[bt](https://pmorissette.github.io/bt/docs/source/overview.html),
[PyBroker](https://www.pybroker.com/en/latest/reference/pybroker.strategy.html),
[vectorbt](https://vectorbt.dev/api/portfolio/base/),
[zipline-reloaded](https://zipline.ml4trading.io/api-reference.html),
[ml4t-backtest](https://www.ml4trading.io/docs/backtest/).

PyBroker 2.0.4 and vectorbt 1.2.2 are newer than the October pins (2.0.2 and
1.2.0); the others are the October versions, which are still the newest.

One peer setting was chosen after seeing a result, and is disclosed for
that reason. ml4t-backtest fills a bar's exits before its entries by
default. Its first 12x90 run gave the same prices, quantities, holdings and
balances as ledgr and listed one bar's fills in another order. The
maintainer then chose its documented `fill_ordering = FIFO`, which fills in
submission order. With this strategy's unlimited cash the setting changes no
price, quantity or balance. PyBroker lists one bar's fills in another order
too and has no such setting.

Disclosure: before this section was committed, all seven adapters were run
on 12x90 in the image, untimed, in a throwaway store, and a development
timing run of 12x90 was made to test the timing command. On 12x90
quantstrat, backtrader, vectorbt and, with the setting above, ml4t-backtest
gave the same trades and balances as ledgr; PyBroker the same decisions with
one bar's fills in another order; bt the same decisions on other sessions;
zipline averages outside the bound. Apart from the ml4t-backtest setting,
nothing here was chosen from those runs. No label is expected in advance on
the four workloads below.

Every peer is assigned every workload. A peer that fails or does not finish
a workload is recorded as such; it is not left out.

Correction, 2026-12-22, after the peer-admission review and before any
timed run. Four October adapters were changed, each for a stated reason,
and the qualifications of those peers made before the change are superseded:

- **quantstrat and PyBroker run quietly.** quantstrat printed one line per
  transaction and PyBroker announced each backtest and drew a progress bar,
  inside the clocks. Console output is not part of the work: where an engine
  has a switch for it, the adapter uses it (`verbose = FALSE`;
  `disable_logging()` and `disable_progress_bar()`). bt already did.
- **bt reads the last eleven rows of its history, not all of it.** October's
  line dropped empty rows from the whole history at every pulse, which
  charged bt for work growing with the square of the pulse count.
- **zipline completes every workload.** Its synthetic calendar is given the
  input's date range, and an input with several bars per day is written as a
  minute bundle and run in minute mode. In minute mode cash, equity and
  holdings at each bar are read from zipline's own portfolio object inside
  the bar callback, because its result table has one row per day; the daily
  bars such a bundle must also carry are aggregated from the minute bars and
  the strategy never reads them.

What each adapter does to an engine's own outputs, beyond renaming columns.
None computes a fill, a price, a balance or a holding.

- **quantstrat** keeps transactions per instrument and exposes no order
  across instruments. Its fills are listed instrument by instrument and then
  put in time order, so within one pulse they are in instrument order. Its
  label therefore says nothing about quantstrat's own order of one pulse's
  fills. Its account has one row before the first input pulse, which the
  comparison leaves out because it compares by pulse. Cash is `End.Eq` minus
  `Net.Value`.
- **bt, PyBroker, ml4t-backtest and zipline** report holdings only for
  instruments that are held. An instrument without a row at a pulse is taken
  as not held. A quantity an engine does report must be a number: the
  adapters of bt, PyBroker and ml4t-backtest stop on a missing one, and
  zipline's rows are checked when they are read. Corrected 2026-12-22 after
  the round 6 review: those three adapters had filled every missing cell
  with zero, a reported quantity that was missing included. The check is one
  pass over the engine's table, inside the clocks.
- **ml4t-backtest** is asked to record holdings at every bar
  (`holdings_sampling = "bar"`), which it does not do by default and which
  costs it time and memory inside the clocks. Its portfolio rows are those
  of kind `bar`, and its fills are read in its own `fill_sequence` order.

### Two more ledgr rows, added 2026-12-22

At the maintainer's direction, before any timed run that includes them.

- **ledgr v0.2.2** (`ledgr_v022`), the release before the core was
  rewritten, pinned by the commit of its tag, `7539be45`, and built in the
  image like the measured ledgr. It is the first point of the version
  series: old ledgr, new ledgr and the peers measured by one method. It runs
  the same strategy through the public API it had: `ledgr_run()` and
  `ledgr_results()`, with the strategy's state returned as `state_update`
  and features read through `ctx$vec`. Adapter:
  `suite/r_peers/ledgr_v022.R`. It is compared with the measured ledgr like
  any peer. v0.2.2 keeps no table of decisions, so its decisions are read
  from its fills: the position after a fill, stated at the pulse before it.
  For this row "same decisions" therefore adds nothing to "same fills". Its
  averages are read at the sampled pulses with `ledgr_pulse_snapshot()`.
- **ledgr sweep** (`ledgr_sweep`): the measured ledgr through
  `ledgr_sweep()` with one candidate and
  `ledgr_sweep_retention("completed", "closed")`. Nothing is stored; the
  call keeps equity at every pulse and closed trades, and no fills, cash or
  holdings. Adapter: `suite/r_peers/ledgr_sweep.R`. It is compared with the
  same ledgr's durable run and with nothing else: equity at every pulse and
  the realised result of every closed trade must agree within the balance
  bound. Its clocks are shown beside the others as a row that keeps less. It
  has no ratio against any engine, because no peer row keeps the same
  reduced outputs. A sweep leaves no run record, so what is checked after
  the clock is the sweep's own account of the captured call, one candidate
  and finished, and that an arm's other calls gave equal outputs. Corrected
  2026-12-22 after the round 6 review: the adapter had made that check
  inside the clock.

Disclosure: before this section was committed, both rows were run on 12x90
in a throwaway store, with a development timing of each to test the
commands. v0.2.2 gave the same trades and balances as the measured ledgr;
the sweep gave the same equity and closed trades, with no difference at
all. Nothing here was chosen from those runs.

### How the engines are grouped

Decided by the maintainer on 2026-12-22. Results are shown in two groups.
ledgr's peers in the narrow sense are the event-driven engines: quantstrat,
backtrader, bt, PyBroker, zipline-reloaded and ml4t-backtest. PMwR and
vectorbt are shown as a reference class, measured the same way. The grouping
changes nothing that is measured.

### What each workflow leaves after a run

As the adapters in this study use each engine, not a statement of what an
engine could be configured to do.

| Engine | In memory after the run | On disk after the run |
| --- | --- | --- |
| ledgr | fills, equity and cash per pulse | the run in its store: every fill, equity per pulse, and a run record with the hashes of the data and the configuration, from which positions can be rebuilt |
| ledgr v0.2.2 | the same | the same kind of store, in its older format |
| ledgr sweep | equity per pulse and closed trades | no results; the snapshot of the input it was prepared from |
| PMwR | journal of trades, cash, wealth and positions per pulse | nothing |
| quantstrat | transactions per instrument, account and portfolio tables | nothing |
| backtrader | the broker's order notifications and the values the strategy recorded per bar | nothing |
| bt | transactions, values, cash and positions per bar | nothing |
| PyBroker | orders, portfolio and positions per bar | nothing |
| vectorbt | order records, cash, value and assets per bar | nothing |
| zipline-reloaded | its result table with transactions and positions; in minute mode also cash, equity and holdings read at every bar | no results; its input bundle |
| ml4t-backtest | fills, portfolio state and holdings per bar | nothing |

Environment: `docker/Dockerfile` with `docker/packages.lock.csv` for the R
packages and one `docker/python/<peer>.lock` per Python peer.

## Workloads and inputs

| Workload | Input file | Runs per arm |
| --- | --- | --- |
| 12x90 (qualification only) | `inputs/12x90.csv` | 1 |
| 10x7200 | `inputs/10x7200.csv` | 1 |
| 1166x252 | `inputs/1166x252.csv` | 1 |
| 500x1260 | `inputs/500x1260.csv` | 1 |
| 20x23400 | `inputs/20x23400.csv` | 1 |
| 12x90_N100 | `inputs/12x90.csv` | 100 |

500x1260 was added on 2026-12-22 at the maintainer's direction, before any
run on it: five hundred instruments over five years of daily bars, a common
size for an equity study and an anchor of ledgr's October design. Like
12x90 it uses the simulator's prices unchanged. A wider stress workload,
1166x7200, is accepted and not yet built: one timed process per engine, its
own limit, no ranking.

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
- **Same equity and closed trades:** for the sweep row only. Its equity at
  every pulse and its closed trades agree with the same ledgr's durable run.
  It keeps nothing else, so nothing else is compared. No ratio.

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
- Order: workloads as listed above; within each, every peer's five
  processes in the order the peers are listed, then ledgr's.
- Every timed process must have done the planned work: its files carry the
  token its launcher gave it, and they show the planned number of fresh runs
  in each arm, each finished, none counted twice, with results that hash to
  the qualified ones. Otherwise the engine's block is invalid.
- Math libraries run single-threaded for every engine
  (`OMP_NUM_THREADS=1`, `OPENBLAS_NUM_THREADS=1`, `MKL_NUM_THREADS=1`,
  `NUMEXPR_NUM_THREADS=1`, `NUMBA_NUM_THREADS=1`); `TZ=UTC`;
  `PYTHONHASHSEED=0`. An engine's own parallelism, such as ledgr's DuckDB
  threads or a peer's data-frame library, is left at its default. The CPUs
  and memory given to the container are recorded.
- Every engine's packages are compiled when the image is built, as far as
  the language does that at installation: R packages byte-compiled, Python
  packages compiled to bytecode. No timed process pays for it.
- Before its five timed processes, every engine runs one priming process on
  the same workload, ledgr included. Decided by the maintainer on 2026-12-22,
  before any timed run with the new peers. The reason: vectorbt and PyBroker
  compile their own library code the first time it runs and keep it on disk.
  In a fresh container, on 12x90, vectorbt's first process took 17.0 s and
  its next two 4.3 s and 4.4 s; PyBroker's 2.9 s, then 1.1 s and 1.0 s; the
  compiled files appeared after the first process and none after. That cost
  is paid once per installation, as R pays for compiling a package when it
  is installed, so it is not charged to each timed process. It is not hidden
  either: the priming process's clocks are kept and reported apart. They are
  not called a first run after installation, because an earlier
  qualification or workload in the same container may already have compiled
  part of an engine's code; what was cached before a priming process ran is
  not known. What every fresh process pays, such as importing a package and
  loading its compiled code, stays in the cold clock.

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

A Python engine reads the same two kernel figures at the same boundaries,
in `suite/python/run.py`.

`suite/memory_check.R` qualifies the reading: it must report a 400 MB vector
as 390 to 420 MB, show that the old peak remains without a reset and is gone
after one, and see a child process. Every timing run executes it first, on
its own host, and keeps the result in its record.

## Limits

- 20 minutes per attempt. An attempt over the limit is stopped and kept as
  censored, and the rest of that engine's runs on that workload are kept as
  unrun. Clocks of the runs that did finish are kept and never summarised.
- 180 minutes in total for a window's timed runs. An attempt gets its 20
  minutes or what is left of the 180, whichever is less. A release run is
  one window: it names its release and there is one per release. The 180
  minutes were set for ledgr and PMwR alone. Whether they hold for eleven
  rows on five timed workloads is decided here, from how long the
  qualifications take, before any timed run with the new peers.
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
- A sweep candidate keeps equity and closed trades. ledgr has no public way
  to keep a candidate's fills, cash or holdings in memory, so the sweep row
  cannot be checked on trades and balances and has no ratio. Added
  2026-12-22 with the sweep row.
