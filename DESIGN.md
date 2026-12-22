# ledgr-bench design

Status: accepted by the maintainer on 2026-12-22. Drafted by Claude; Codex
reviewed it twice, and round 2 returned PASS_AFTER_PATCHES with its three
patches applied. "Compute once" was added afterwards and is not yet
reviewed. Build steps 1 and 2 are done for 12x90. Of step 3, the four
workloads are qualified on ledgr `a25ec6f2` and the memory reading is
qualified. Of step 4, the timing command is built and rehearsed on 12x90
only; no timed record exists.

This page fixes the decisions that are expensive to change later: what the
repository promises, what a record contains, and how a ledgr version is
chosen. Clock and comparison rules live in `suite/protocol.md`, not here.

## What the repository promises

1. **Results replay exactly on the recorded image and CPU.** Given a record,
   the same image on the same kind of CPU, reading the same input bytes,
   gives the same decisions, fills, cash, holdings and equity for each
   engine. The record names the CPU and its features so a replay knows
   whether this promise applies. Replay checks it; a difference is kept as a
   failure, never explained away.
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
bench setup     --ledgr <tag|branch|commit>
bench qualify   --ledgr <ref> --engines ledgr,pmwr --workload 12x90
bench measure   --ledgr <ref> --engines ledgr,pmwr --workload <name>
bench reproduce records/<id>
```

`bench` is a thin wrapper over the existing suite scripts. It is not a
general peer orchestrator.

- `qualify` runs each engine's pinned native workflow, checks its lifecycle
  and labels the pair: same trades and balances, same decisions only, or a
  named residual. It never times.
- `measure` needs a completed `qualify` for the same workload, inputs,
  engines, ledgr commit, engine files and image. The label does not block
  timing. It decides only whether a ratio may be shown: a same-decisions-only
  pair, such as ledgr and PMwR 1.3-0 today, gets absolute clocks side by side
  and no ratio.

## Compute once

Added 2026-12-22 at the maintainer's direction: evidence is not produced
again when nothing that decides it has changed.

- Each engine's work on a workload has an identity: the engine and its exact
  version (a ledgr commit, a peer's package version), the image, the input
  hash, the workload, the settings, the CPU, and the hashes of the files that
  run that engine. An edit elsewhere in the repository does not change it.
- Results made under an identity are stored under its hash and reused. A new
  ledgr commit therefore reruns ledgr only; the peers' stored results are
  compared with it. A record says for each engine whether its results were
  computed for it or reused, and from which record.
- Timings follow the same rule, with the host added to the identity: CPU,
  kernel, container engine version and the CPUs and memory given to the
  container. A peer is timed once per identity in a reserved window. Its
  cost: clocks shown side by side can come from different sessions, so each
  carries its date and host, and a changed host identity means timing again.
- `reproduce` is the exception. A replay is somebody checking, so it always
  computes again.

## Reference platform

The container image is the environment. It holds R 4.6.1, the compiler, the
peers and their dependencies, and ledgr's dependencies, installed from one
dated CRAN snapshot when the image is built. The build recipe and lock file
are in this repository. The built image is published and named by digest, so
a replay does not depend on the snapshot service still answering.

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
  keyed by the commit and the image digest. It is never loaded from source.
  The run checks that the loaded package comes from that library.
- The source defaults to the public ledgr repository. A local clone supplies
  committed objects only; uncommitted edits can never be measured. A commit
  that is not public makes a record that is not a reference record.
- A ledgr commit that does not build against the image's packages, or lacks
  the public API the adapter needs, fails with a clear message. No second
  adapter, and no silent dependency update.

## Dependencies

- The lock file lists every installed package with version, source and
  SHA-256. Peers taken from GitHub are pinned by commit and archive hash.
- A different set of packages means a new image, which is a new environment.
  One record never mixes environments.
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
- The new files are validated for keys, dimensions, price ordering and
  funding, including the plain 12x90 file. The two summary numbers per
  dataset in `records/20261030-ws5-qualification/input_qualification.csv`
  serve as a sanity check only; they cannot prove the files are the same.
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
engine process reads the kernel's own peak for each phase, which is exact
where a sampler gives a lower bound. The cost is coverage: an engine that
starts child processes is not covered, so a run with a live child at a phase
boundary is refused. The plan states the details.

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

A reference record refuses to start from a harness tree with uncommitted
changes. The October folders under `records/` have no manifest and are
historical.

The report reads one named record, offline. A report on an incomplete study
says preliminary and keeps missing and non-equivalent rows visible.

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
- **The published series is the release runs only**, one point per release.
  Each point pairs ledgr with a peer timed under the same host identity.
- **The first point stays clean.** Until the v0.3.0 release run is done,
  there is no development timing of the four slice workloads.
- A page that presents results is generated from named records and needs
  the maintainer's acceptance. It says that ledgr is developed against these
  workloads and the peers are not.

Discussed and not built: skipping the agreement check when ledgr's results
are byte-identical to the last release's; ad-hoc shapes for development
runs; an availability-aware workload, to be designed with the full peer
study; rebuilding the reuse store from committed records.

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

- First: ledgr against PMwR 1.3-0 on 10x7200, 1166x252, 20x23400 and
  12x90_N100, as revision 35 defines.
- After ledgr v0.3.0: quantstrat, backtrader, bt, zipline-reloaded and
  PyBroker. `ml4t-backtest` is a parked candidate, not an assignment.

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
