# ledgr-bench agent notes

Read [DESIGN.md](DESIGN.md) first. It is short and binding.

## Rules

1. Before any comparative run, timed or not, the plan is committed:
   workloads, strategy, each peer's workflow, inputs, bounds, clocks,
   repetitions and their order, the per-attempt limit and the total budget.
   The current plan is [suite/plan_pmwr_slice.md](suite/plan_pmwr_slice.md).
2. Keep every attempt. No outlier removal, no retry to get a better number,
   no quiet budget reset. A correction records its reason and invalidates
   the qualifications it touches.
3. Codex reviews twice: when a peer or workload is admitted, and before a
   record is published.
4. The maintainer accepts anything outward: a published record, report or
   image, a new peer, a push, a bug report to another project.
5. CI checks agreement, input hashes and manifests. It never times.
6. No private data. No claim wording: nothing here says one engine is
   faster than another until the full study is accepted.

## Working here

- ledgr is used through its installed public API only. A missing public
  capability is a finding to report, not permission to read ledgr's store
  tables or internals.
- No adapter creates, corrects, restamps or rounds a peer's output to reach
  agreement.
- Run everything through `bench.R` inside the image. Do not run timed work
  without the maintainer's word that the machine is free.
- Records are never overwritten. A new run gets a new record ID.
- Never commit `results/`, credentials, or files with a local user path.
  ASCII or UTF-8 only.
- The October folders under `records/` and the legacy driver are history.
  Do not edit them.
