# ledgr-bench design

Status: accepted by the maintainer on 2026-12-22. Drafted by Claude; Codex
reviewed it twice, and round 2 returned PASS_AFTER_PATCHES with its three
patches applied. Everything added afterwards, and the code, went through two
more Codex reviews on 2026-12-22, both CHANGES_REQUIRED; what was fixed,
declined and left open is under "Open after the reviews". Build steps 1 and
2 are done for 12x90. Of step 3, the four workloads are qualified for ledgr
`f40f158e` against eight peers, and the memory reading is qualified. Of
step 4, the timing command is built; no release record exists.

This page fixes the decisions that are expensive to change later: what the
repository promises, what a record contains, and how a ledgr version is
chosen. Clock and comparison rules live in the committed plan,
`suite/plan.md`. `suite/protocol.md` is the October protocol and
is history.

## What the repository promises

1. **Results replay exactly on the recorded image and CPU.** Given a record,
   the same image on the same kind of CPU, reading the same input bytes,
   gives the same decisions, fills, cash, holdings and equity for each
   engine. The record names the CPU and its features so a replay knows
   whether this promise applies. Replay checks it; a difference is kept as a
   failure, never explained away. Decisions are checked as far as an
   engine's outputs state them: every decision that could be executed, and
   averages at the pulses where they were read. A record whose manifest has
   no `decision_controls` carries a hash of results only, so its replay
   proves results.
2. **Elsewhere, results agree within the protocol's bounds.** On another
   CPU, even in the same image, decisions must match exactly and
   floating-point values must stay inside the bounds the protocol declares.
   Bit identity across machines is not promised.
3. **Timings replay as a procedure, not as numbers.** A timing replay makes a
   new record with its own host description and its own seconds.
4. **No result here is a public performance claim** until the full study is
   complete, rendered from an accepted record and accepted by the maintainer.

## One entry point

```
Rscript bench.R qualify   --ledgr=<tag|branch|commit> --workload=<name>
Rscript bench.R measure   --ledgr=<ref> --workload=<name,name> --run=release|development [--engines=pmwr,ledgr]
Rscript bench.R reproduce --record=records/<id>
Rscript bench.R inputs    --ledgr=<ref> --workload=<name>
```

`bench.R` is a thin wrapper over the suite scripts. It is not a general peer
orchestrator. There is no separate setup command: each command resolves and
builds the ledgr it names. `qualify` always runs the pair.

- `qualify` runs each engine's pinned native workflow, checks its lifecycle
  and labels the pair: same trades and balances, same decisions only, or a
  named residual. It never times.
- `measure` needs a completed `qualify` for the same workload, inputs,
  engines, ledgr commit, engine files and image. The label does not block
  timing. It decides only whether a ratio may be shown: a same-decisions-only
  pair, such as ledgr and PMwR 1.3-0 were, gets absolute clocks side by side
  and no ratio.

## Compute once

Added 2026-12-22 at the maintainer's direction: evidence is not produced
again when nothing that decides it has changed.

- Each engine's work on a workload has an identity: the engine and its exact
  version (a ledgr commit, a peer's package version), the image, the input
  hash, the workload, the options its process is launched with, the
  settings, the CPU, and the hashes of the files that run that engine. An
  edit elsewhere in the repository does not change it.
- The image is named three ways, because a container cannot name itself: its
  base image by digest, the hashes of its recipe and lock file, and the
  identifier its launcher declares. Reuse across differently built images
  needs all three to be equal.
- Results made under an identity are stored under its hash and reused. A new
  ledgr commit therefore reruns ledgr only; the peers' stored results are
  compared with it. A record says for each engine whether its results were
  computed for it or reused, and from which record.
- Timings follow the same rule, with the host added to the identity: the
  CPUs the process may use, the CPU and memory limits, the kernel, the
  filesystem the engines write to, and the container engine, host power plan
  and host storage its launcher declares. A release run refuses to start
  without those declarations. A peer is timed once per identity. Its cost:
  clocks shown side by side can come from different sessions, so each
  carries its date and host, and a changed host identity means timing again.
- Stored timings are reused only if their files still hash as stored, they
  cover all five processes, and they were admitted by the same checks and
  against the same qualified results as today's.
- A block of a release run that was started once is not timed again, whether
  it finished, failed or was censored, unless the run states a correction,
  which its record keeps.
- `reproduce` is the exception. A replay is somebody checking, so it always
  computes again.

## Reference platform

The container image is the environment. It holds R 4.6.1, the compiler, the
peers and their dependencies, and ledgr's dependencies, installed from a
dated CRAN snapshot when the image is built, with the exceptions the lock
file names. The build recipe and lock file are in this repository. The
intent is to publish the built image and name it by digest, so that a replay
does not depend on the snapshot service still answering. It is not published
yet: every record says its image is declared by the launcher, and none is a
reference record.

Runs outside the container are not supported for now.

Timings in the image on the maintainer's Windows host run inside a virtual
machine. They describe that environment only and are never pooled with the
October native Windows numbers. A record states the CPUs and memory given to
the container, the host power plan, and each host control that could not be
applied.

The October Windows driver stays in the repository until the container path
covers what the PMwR slice needs from it. It is then removed in one reviewed
commit.

## Choosing a ledgr version

- `--ledgr` takes a tag, a branch or a commit. Setup resolves it once to a
  full commit hash, fetches exactly that commit into a fresh build folder and
  verifies it.
- The record stores the name asked for and the hash. The hash is the
  identity; a replay uses the hash even if the name has moved.
- ledgr is built without vignettes or manual and installed into a library
  keyed by the commit and the image (its recipe, lock file and declared
  identifier). It is never loaded from source. Every engine process checks
  that the package it loaded comes from that library.
- The source defaults to the public ledgr repository. A local clone supplies
  committed objects only; uncommitted edits can never be measured. A commit
  that is not public makes a record that is not a reference record.
- A ledgr commit that does not build against the image's packages, or lacks
  the public API the adapter needs, fails with a clear message. No second
  adapter, and no silent dependency update.

## Dependencies

- The lock file lists every package installed on top of the base image, with
  version, source and SHA-256. R itself and its base and recommended
  packages come with the base image, which is pinned by digest. Peers taken
  from GitHub are pinned by commit and archive hash.
- A different set of packages means a new image, which is a new environment.
  One record never mixes environments, and a record is replayed in the image
  it was made in.
- One package can be taken from a later snapshot than the image's, by name,
  while its dependencies stay where they are. The lock file records the
  snapshot of every package. PMwR 1.3-1 is pinned this way since 2026-12-22.
- Python peers, when they arrive, keep their `uv` lock files.

## Inputs

- An input is its bytes, fixed by a committed SHA-256, and every run on every
  platform reads those bytes. Small inputs are committed. Changed 2026-12-22
  at the maintainer's direction: an input too large to commit is not shipped.
  It is made again in the image from its recorded recipe and producing ledgr
  commit, and refused unless it hashes to the committed value. The hash, not
  the generator, is what a run trusts; a machine where the file comes out
  different stops with a clear message.
- The October input files were not kept, and no byte hashes of them were
  recorded. The inputs here are therefore new files made by the October
  recipe, not recovered October files: ledgr's public simulator at a pinned
  commit, with the unchanged `suite/geometry.R`. The producing commit, image
  and arguments are recorded, and the resulting bytes are hashed.
- The recipe checks finite positive prices and their ordering for every
  file, and the funding bound for the three scaling files. Keys and
  dimensions are checked by the engines' own runs, which must cover every
  instrument at every pulse. The two summary numbers per dataset in
  `records/20261030-ws5-qualification/input_qualification.csv` serve as a
  sanity check only; they cannot prove the files are the same.
- Every October comparison control is requalified on the new files. None is
  inherited.
- No bench-owned generator.

## Engines

Each engine runs as its own process: an input file and an empty output
folder go in; the engine's own outputs and a timing file come out. A keyed
projection of an engine's own facts is allowed and disclosed. No adapter
creates, corrects, restamps or rounds a peer's output to reach agreement.

The ledgr adapter uses public surfaces only. A missing public capability is
a finding, not permission to read internals.

The protocol owns the clock definitions, the distinct-run evidence and the
check that a completed run was not silently reused. Those carry over from the
October suite.

## Memory

Memory measurement is settled before the first timed record, not after. It
separates cold preparation, warm execution and the retained baseline. Linux
resident memory is reported under its own name; it is not the Windows
private-bytes figure in the October records.

Changed 2026-12-22 while building it: there is no outside sampler. Each
engine process reads the kernel's own peak for each phase. That figure
cannot miss a short peak the way a sampler can, but it is the kernel's
accounting, which the kernel documents as approximate. The cost is coverage:
an engine that starts child processes is not covered, so a run with a live
child at a phase boundary is refused. The plan states the details.

## Records

A record is one folder, `records/<id>/`, of ordinary committed files:
`manifest.json`, every attempt with its outcome, the labels and decisive
differences, the raw repetitions, memory phases and the installed-package
list. A record whose engine outputs are too large to commit keeps the hash
of each engine's results instead. Its replay is exact when the hashes are
equal and fails otherwise: without the outputs, a difference on another CPU
cannot be checked against the bounds.

`manifest.json` is a small versioned index. It holds what varies per record:
record ID, date, mode, reference or not, harness commit, ledgr name and hash,
image digest, input hashes, protocol file hash, the qualification it rests
on, the commands, the CPU model and features, and the container and host
allocation. What the image and
harness commit already fix is referenced, not repeated.

`bench reproduce` reads only the manifest. It never resolves a tag or branch
again, never falls back to a current default and never overwrites a record.
The input recipe and, where the archived harness has one, the comparison
come from the harness commit the record names, not from the current
checkout.

A timing record also keeps, for every process, its own clocks, phases,
memory rows and run books, whatever its outcome, and for every workload the
input hash, the qualified result and decision hashes and the full identity
its timings were stored under. `reproduce` replays qualification records
only; replaying a timing record as a procedure is not built.

A reference record refuses to start from a harness tree with uncommitted
changes. The October folders under `records/` have no manifest and are
historical.

The report reads one named record, offline. A report on an incomplete study
says preliminary and keeps missing and non-equivalent rows visible.

## What this repository is for

Decided by the maintainer on 2026-12-22. This repository owns the scope,
method and publication of the peer study; ledgr's own documents are to say
so in one amendment, and until they do, ledgr's accepted peer design is
history here, not a requirement.

Three uses share one tool:

- **A version series.** ledgr against itself, one point per release, on
  workloads that never change. It starts at v0.2.2, so that the published
  v0.2.2, PMwR and the current ledgr are measured by the same machinery; that
  needs a second ledgr adapter for the v0.2.2 interface.
- **A peer comparison.** ledgr and its peers, published. Peers are timed
  once and reused, so a ledgr release adds only ledgr's own run. The page
  that presents it is generated again at every release, grouped by kind of
  engine: the event-driven engines are ledgr's peers; PMwR and vectorbt are
  shown as a reference.
- **Capability checks.** When ledgr gains a capability, it gets one
  workload, ledgr alone at first, timed once as a baseline; after that the
  series carries it. A peer comparison only where peers have the capability.

The first published version is: the eight peers, the regular workloads
including 500x1260, ledgr's sweep rows, a factual table of what each engine
keeps after a run, and the generated page. A strategy with sizing and costs
and a workload with instruments that enter and leave come after it.
October's authoring comparison, its spot-FIFO rows and its 10- and 1000-run
sessions are dropped.

## Release runs and development runs

Agreed with the maintainer on 2026-12-22. The same tool serves both; the
rules keep them apart.

- **Release run.** One per ledgr release, on the final release commit, in a
  reserved window. It is declared before it starts and its record is
  committed whatever it shows, failed and censored attempts included. It is
  not a release gate.
- **Development run.** Any ledgr commit, including one that is not public,
  whenever the machine allows, on one workload or several. It stores nothing
  for reuse, and its record stays in a local folder outside this repository.
- **No promotion.** A development run never becomes a published result.
  `measure` enforces the separation: a development run refuses a record
  folder inside this repository and neither reads nor writes stored timings;
  a release run refuses a ledgr commit that is not public, other limits than
  the plan's, a missing host declaration, and the qualification-only 12x90.
- **The published series is the release runs only**, one point per release.
  Each point pairs ledgr with a peer timed under the same host identity.
- A page that presents results is generated from named records and needs
  the maintainer's acceptance. It says that ledgr is developed against these
  workloads and the peers are not.

Discussed and not built: skipping the agreement check when ledgr's results
are byte-identical to the last release's; ad-hoc shapes for development
runs; an availability-aware workload, to be designed with the full peer
study; rebuilding the reuse store from committed records.

## Open after the reviews

Codex reviewed the code three times on 2026-12-22: rounds 3 and 4, and
round 5 as the review rule 3 asks for when peers are admitted. All three
returned CHANGES_REQUIRED. The review texts are not committed here. The
fixes to round 5 have not been reviewed; the next review is the one the
rules require before a record is published.

Round 5 found every adapter running the plan's strategy, none replacing a
peer's numbers with ledgr's, and every recorded label supported. Its fixes:
the launch time is taken immediately before the process starts, not before
the attempt is written; quantstrat and PyBroker run quietly; bt no longer
scans its whole history at every pulse; each Python engine checks that its
environment is exactly what its lock file lists; a peer whose qualification
failed is carried as not timed instead of stopping the run; a Python peer's
kept outputs reach the full replay comparison; the plan states each
adapter's projections; identities carry the whole image; a release name
must resolve to the commit measured; the priming clocks are no longer
called a first run after installation.

Round 6 (2026-12-22) reviewed those fixes, the two ledgr rows, 500x1260 and
the sixty records made with them: changes required, seven findings. It found
seven of the twelve round 5 findings fixed and five partly, both ledgr rows
running the plan's strategy through their own public interfaces, their
identities separate, and every recorded label supported. Its fixes: the
adapters of bt, PyBroker and ml4t-backtest stop on a reported quantity that
is missing instead of reading it as flat; the sweep's own status is checked
after the clock, not inside it; an attempt stopped by an error in the tool
is closed as stopped, and a block stopped while its processes are collected
keeps their captures; the table of what each workflow leaves and zipline's
description say what minute mode does. Two findings were declined and are
listed below. The fixes to round 6 have not been reviewed.

A test made for round 6 showed what an interrupt does. An interrupt signal
sent to the tool while an engine process runs ends that process and not the
tool: the attempt is recorded as failed with what the process had written,
and the tool goes on to the next engine. A qualification stopped that way
is recorded as one that did not complete, which a timing run carries as not
timed until the qualification is run again and completes. To stop the tool
itself the container has to be stopped, and then the record is what was
written before each launch.

What the code does now, as far as its own checks and rehearsals show:

- Between an arm's start and finish there is only the engine's runs.
- Every input, stored qualification and stored timing is checked before
  anything is timed. A manifest exists from the start of a timing run and is
  rewritten when it ends, including after an error or an interrupt.
- Each timed process keeps its clocks, phases, memory rows and books; one
  that failed, was censored or was refused keeps its captures too.
- A timed process counts only if its files carry the launcher's token, its
  books and memory rows are complete, it did the planned number of fresh,
  finished runs in each arm, and its results hash to the qualified ones.
- Identities cover the image recipe and declared image, the launcher, the
  CPUs allowed, CPU quota and period, memory limit, work filesystem and the
  launcher's host declarations. Stored payloads are used only if they are
  the one asked for, complete, and unchanged.
- A release run names its release, runs once per release, uses the plan's
  limits in one window, and does not time a started block again without a
  stated correction.
- "Exact" replay covers decisions; replay uses the archived harness's input
  recipe and comparison, and says whether its image was declared.

Declined, with the reason:

- Writing each engine's work straight into the record folder, so that a
  process killed from outside leaves it behind. The record folder is a host
  mount; writing engine output there would change what is timed. The
  manifest and the attempt list are written before each launch instead.
- Reading CPU and memory limits from parent groups. Inside the container
  only its own group is visible. A release run refuses a host that shows no
  limit files.
- Putting CPU allocation into the qualification identity. If an allocation
  changed an engine's results, the timed runs would no longer hash to the
  qualified results and would be refused.
- A window ledger that survives across invocations. A release run is one
  invocation and refuses a nonzero "already spent".
- Installing Python packages from built distributions only. lib-pybroker
  and peewee, which zipline needs, are published as source archives only.
  They are built from their hashed archives; the tools that build them are
  held to the lock's date, not to a hash. Two builds of the image may
  therefore differ in those tools. A replay in the same finished image is
  not affected; a rebuilt image is a new environment with a new key.
- Carrying a peer as not timed when its processes finished and its results
  then fail their checks (round 6). That is not an ordinary outcome like a
  peer that cannot finish a workload: it means the peer's results or the
  checks are wrong, and which is not known. The timing command finds it
  before the window opens, stops, and costs no timing.
- Checking each Python environment against its lock again before the window
  opens (round 6). The image is checked against every lock file when it is
  built, the image's key is in every identity, and each engine process
  refuses to finish in an environment that differs from its lock. A third
  check would guard only an image changed after it was built; without it
  such a change costs one attempt.

Not done, and due before a release record is published:

- `reproduce` for a timing record.
- A graded replay of a sweep record. It is replayed by its hashes only, so
  on another CPU a difference in the last digit cannot be told from a real
  one.
- A review of the fixes to round 6.
- A check in CI of every manifest and input note in the repository, beyond
  the two records it replays.
- ledgr's accepted peer design still asks for counterbalanced engine order,
  an outside memory sampler with Windows metrics and a Windows host policy.

## Rules for working here

1. Before any comparative run, timed or not, commit the plan: workloads,
   strategy, each peer's workflow, inputs, bounds, clocks, repetitions and
   their order, the per-attempt limit and the total host budget.
2. Keep every attempt. No outlier removal, no retry to get a better number,
   no quiet budget reset. A correction records its reason and invalidates the
   qualifications it touches.
3. Codex reviews twice: when a peer or workload is admitted, and before a
   record is published.
4. The maintainer accepts anything outward: a published record, report or
   image, a new peer, a bug report to another project.
5. CI runs setup and a small `qualify` on a clean machine on every push, and
   checks input hashes and manifests. It never times.
6. No private data. No claim wording.

## Relation to ledgr's plan

This page discharges nothing in ledgr's macro plan revision 35 or the peer
study's accepted design. The ledgr side still links the four slice rows by
repository, commit and record path.

ledgr's accepted text needs five edits. One is due before any reference
qualification: revision 35 says to preserve the October input hashes, and
there are none, so the new input files need accepting there. Four are due
before a timed reference run: containers are parked there, timings require
the Windows host policy, the clock rule assumes that host, and the memory
rule names Windows metrics.

## Scope

- ledgr against PMwR 1.3-1 on 10x7200, 1166x252, 20x23400 and 12x90_N100,
  as ledgr's revision 35 defines for v0.3.0.
- Since 2026-12-22, at the maintainer's direction and ahead of the order
  first written here: the same workloads against quantstrat, backtrader, bt,
  PyBroker, vectorbt, zipline-reloaded and ml4t-backtest. The plan names
  each peer's version and workflow.
- Accepted by the maintainer on 2026-12-22 and not built: ledgr's sweep as
  extra rows with reduced outputs and no ratio; a 500x1260 workload; a
  1166x7200 stress workload with one timed process per engine; a version of
  the 100-run workload with reduced outputs for every engine.

## Open points, settled by running

1. Which ledgr commit produces the input files. Probed 2026-12-22 for 12x90
   only: the unchanged recipe on ledgr `1ededc25` gives a file whose PMwR run
   ends with the same cash as the October record, to 15 digits. The three
   scaling files are not probed.
2. How wide the timing spread is inside the container.
3. Whether publishing the image is acceptable, including the licences of the
   packages it redistributes.

Answered by a probe on 2026-12-22, in a throwaway local image:

- The public `rocker/r-ver:4.6.1` image already pins a CRAN snapshot dated
  2026-10-28. It serves PMwR 1.3-0 and every ledgr dependency as checked
  binaries; DuckDB there is 2.0.0.
- ledgr `1ededc25` builds and loads in that image in 17 seconds.
- The October PMwR adapter runs unchanged on 12x90: 109 fills.
- The October ledgr adapter stops in the strategy at the retired `ctx$vec`
  accessor. Every ledgr function it calls is still exported. Its direct table
  queries for holdings and strategy state were not reached.

## Build order

1. Commit rule 1's full plan. Then run one untimed 12x90 qualification of
   ledgr against PMwR in the image, with its record and manifest. Port only
   the ledgr and PMwR path.
2. Restore that record in a fresh image from its manifest alone. Then CI.
3. Qualify all four workloads, including 100 fresh runs for N100, and qualify
   the memory sampler.
4. Make the ledgr-side edits, measure under the committed plan in a window
   the maintainer reserves, and render the record.
