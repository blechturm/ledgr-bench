# The measured ledgr through ledgr_sweep(): one candidate, the same strategy,
# evaluated in memory with nothing stored. A sweep keeps less than a run:
# equity at every pulse and closed trades, no fills, cash or holdings. It is
# compared with the same ledgr's durable run and never with a peer.
source(file.path(here, "ledgr.R"))

# What this workflow keeps, and so what is checked and hashed for it.
suite_kept <- c("equity", "closed_trades")

suite_run <- function(prepared, trace = FALSE, opening_cash = 1e7, workflow = "sweep", run_id = NULL) {
  exp <- ledgr_experiment(prepared$snapshot, suite_strategy, features = suite_features(),
    asset_state = suite_state(), opening = ledgr_opening(cash = opening_cash),
    cost_model = ledgr_cost_zero(), risk_chain = ledgr_risk_none())
  conditions <- character()
  # The strategy takes no parameters; the grid's one value makes one candidate.
  sweep <- withCallingHandlers(ledgr_sweep(exp, ledgr_strategy_grid(candidate = 1), seed = 20260530L,
    retain = ledgr_sweep_retention("completed", "closed")),
    warning = function(w) {
      conditions <<- c(conditions, paste(class(w)[1L], conditionMessage(w)))
      invokeRestart("muffleWarning")
    })
  equity <- as.data.frame(ledgr_sweep_returns(sweep))
  trades <- as.data.frame(ledgr_sweep_trades(sweep))
  # The sweep's own account of its candidates is returned and checked after the
  # clock, by whoever reads this capture. Changed 2026-12-22 after review: the
  # check stood here, inside the clock.
  list(equity = equity[c("ts_utc", "equity")], closed_trades = trades[c("close_ts_utc", "realized_pnl")],
    candidates = nrow(sweep), status = as.character(sweep$status),
    conditions = conditions, run_id = run_id)
}
