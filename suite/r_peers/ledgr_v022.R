# ledgr v0.2.2, the release before the core was rewritten, through the public
# API it had. Compared with current ledgr like any peer. The snapshot, the
# holdings projection, the pulse sample and the lifecycle checks are the
# current adapter's; the strategy and the run are restated in v0.2.2's
# interface, which had no ledgr_strategy_result() and no per-asset state.
source(file.path(here, "ledgr.R"))

# The same transition rule. v0.2.2 hands a strategy the state it returned at
# the pulse before and reads features through ctx$vec.
suite_strategy <- function(ctx, params) {
  fast <- ctx$vec$feature("fast")
  slow <- ctx$vec$feature("slow")
  usable <- is.finite(fast) & is.finite(slow)
  above <- usable & fast > slow
  before <- ctx$state_prev
  targets <- ctx$hold()
  if (length(before$usable)) {
    enter <- before$usable & usable & above & !before$above
    exit <- before$usable & usable & !above & before$above
    targets[enter] <- 1
    targets[exit] <- 0
  }
  list(targets = targets, state_update = list(above = unname(above), usable = unname(usable)))
}

# Qualification evidence, never timed. Averages at the sampled pulses, read
# one pulse at a time through public inspection.
suite_trace <- function(prepared, times, opening_cash) {
  ids <- prepared$ids
  scores <- data.frame(ts_utc = rep(times, each = length(ids)), instrument_id = rep(ids, length(times)),
    fast = NA_real_, slow = NA_real_)
  for (i in suite_sample(length(times))) {
    pulse <- ledgr_pulse_snapshot(prepared$snapshot, universe = ids, ts_utc = times[i],
      features = suite_features(), cash = opening_cash)
    at <- match(ids, pulse$universe)
    stopifnot(!anyNA(at))
    rows <- (i - 1L) * length(ids) + seq_along(ids)
    scores$fast[rows] <- as.numeric(pulse$vec$feature("fast"))[at]
    scores$slow[rows] <- as.numeric(pulse$vec$feature("slow"))[at]
  }
  scores
}

# v0.2.2 keeps no table of decisions. A decision is read from the fill it
# caused: the position after a fill, stated at the pulse before the fill.
suite_intent <- function(fills, times) {
  pulse <- match(as.numeric(fills$ts_utc), as.numeric(times))
  stopifnot(!anyNA(pulse), all(pulse > 1L))
  after <- stats::ave(fills$qty, fills$instrument_id, FUN = cumsum)
  data.frame(ts_utc = times[pulse - 1L], instrument_id = fills$instrument_id, target = as.numeric(after))
}

suite_run <- function(prepared, trace = FALSE, opening_cash = 1e7, workflow = "durable", run_id = NULL) {
  stopifnot(identical(workflow, "durable"))
  exp <- ledgr_experiment(prepared$snapshot, suite_strategy, features = suite_features(),
    opening = ledgr_opening(cash = opening_cash), cost_model = ledgr_cost_zero(),
    risk_chain = ledgr_risk_none())
  conditions <- character()
  bt <- withCallingHandlers(ledgr_run(exp, run_id = run_id, seed = 20260530L),
    warning = function(w) {
      conditions <<- c(conditions, paste(class(w)[1L], conditionMessage(w)))
      invokeRestart("muffleWarning")
    })
  on.exit(close(bt), add = TRUE)
  f <- as.data.frame(ledgr_results(bt, "fills"))
  equity <- as.data.frame(ledgr_results(bt, "equity"))
  fills <- data.frame(ts_utc = f$ts_utc, instrument_id = f$instrument_id,
    qty = ifelse(f$side == "BUY", f$qty, -f$qty), price = f$price, fee = f$fee)
  list(fills = fills, equity = equity[c("ts_utc", "cash", "equity")],
    holdings = suite_holdings(fills, equity$ts_utc, prepared$ids),
    scores = if (trace) suite_trace(prepared, equity$ts_utc, opening_cash),
    intent = if (trace) suite_intent(fills, equity$ts_utc),
    conditions = conditions, run_id = bt$run_id)
}
