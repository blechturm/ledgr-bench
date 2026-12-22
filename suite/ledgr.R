# ledgr through its installed public API only: exported functions and the
# result tables of ledgr_results(). No store tables are queried and no
# internal context accessor is used. Durable ledgr_run() is the only workflow.

# SMA5/SMA10 transition rule. The first usable pair seeds state without
# trading; later usable transitions trade; unknown scores hold.
suite_strategy <- function(ctx, params) {
  fast <- ctx$fast
  slow <- ctx$slow
  usable <- is.finite(fast) & is.finite(slow)
  above <- usable & fast > slow
  enter <- ctx$state$usable & usable & above & !ctx$state$above
  exit <- ctx$state$usable & usable & !above & ctx$state$above
  targets <- ctx$hold()
  targets[enter] <- 1
  targets[exit] <- 0
  ledgr_strategy_result(targets, above = above, usable = usable)
}

suite_features <- function() ledgr_feature_map(
  fast = ledgr_ind_ttr("SMA", input = "close", id = "fast", n = 5L),
  slow = ledgr_ind_ttr("SMA", input = "close", id = "slow", n = 10L))

suite_state <- function() list(above = FALSE, usable = FALSE)

suite_prepare <- function(csv_path, out) {
  snapshot <- ledgr_snapshot_from_csv(csv_path, db_path = file.path(out, "snapshot.duckdb"),
    snapshot_id = "suite_transition", price_basis = "split_adjusted")
  # The universe, for the per-pulse holdings projection below.
  ids <- unique(utils::read.csv(csv_path, colClasses = c("NULL", "character", rep("NULL", 5L)))[[1L]])
  list(snapshot = snapshot, ids = sort(ids, method = "radix"))
}

# Per-pulse quantities as a keyed projection of ledgr's own fills onto its own
# equity pulses. ledgr has no per-pulse holdings table; nothing is simulated.
suite_holdings <- function(fills, times, ids) {
  pulse <- match(as.numeric(fills$ts_utc), as.numeric(times))
  column <- match(fills$instrument_id, ids)
  stopifnot(!anyNA(pulse), !anyNA(column))
  change <- matrix(0, length(times), length(ids))
  if (nrow(fills)) {
    cell <- (column - 1L) * length(times) + pulse
    total <- rowsum(fills$qty, cell)
    change[as.integer(rownames(total))] <- total[, 1L]
  }
  held <- apply(change, 2L, cumsum)
  dim(held) <- dim(change)
  data.frame(ts_utc = rep(times, each = length(ids)), instrument_id = rep(ids, length(times)),
    qty = as.numeric(t(held)))
}

# The pulses whose averages are read: all of them up to 200 pulses; beyond
# that the first 20, the last, and 180 spaced evenly between. Fixed by the
# plan before any run, because ledgr reads them one pulse at a time.
suite_sample <- function(pulses) if (pulses <= 200L) seq_len(pulses) else
  unique(c(1:20, as.integer(round(seq(21, pulses, length.out = 180L)))))

# Qualification evidence, never timed: ledgr's recorded decision targets at
# every pulse and its feature values at the sampled pulses, read through
# public inspection.
suite_trace <- function(prepared, bt, holdings, opening_cash) {
  d <- as.data.frame(ledgr_results(bt, "diagnostics"))
  d <- d[d$stage == "decision", c("ts_utc", "instrument_id", "target", "position_before")]
  times <- sort(unique(d$ts_utc))
  key <- function(x) paste(format(x$ts_utc, "%Y-%m-%dT%H:%M:%SZ", tz = "UTC"), x$instrument_id)
  at <- match(key(holdings), key(d))
  stopifnot(nrow(d) == nrow(holdings), !anyNA(at),
    identical(as.numeric(d$position_before[at]), holdings$qty))
  chosen <- suite_sample(length(times))
  read <- do.call(rbind, lapply(chosen, function(i) {
    pulse <- ledgr_pulse_snapshot(prepared$snapshot, universe = prepared$ids, ts_utc = times[i],
      features = suite_features(), cash = opening_cash, asset_state = suite_state())
    data.frame(ts_utc = times[i], instrument_id = prepared$ids,
      fast = as.numeric(pulse$fast[prepared$ids]), slow = as.numeric(pulse$slow[prepared$ids]))
  }))
  scores <- data.frame(ts_utc = rep(times, each = length(prepared$ids)),
    instrument_id = rep(prepared$ids, length(times)), fast = NA_real_, slow = NA_real_)
  at <- match(key(read), key(scores))
  stopifnot(!anyNA(at))
  scores$fast[at] <- read$fast
  scores$slow[at] <- read$slow
  scores$sampled <- rep(seq_along(times) %in% chosen, each = length(prepared$ids))
  scores$target <- as.numeric(d$target[match(key(scores), key(d))])
  stopifnot(!anyNA(scores$target))
  scores
}

suite_run <- function(prepared, trace = FALSE, opening_cash = 1e7, workflow = "durable", run_id = NULL) {
  stopifnot(identical(workflow, "durable"))
  exp <- ledgr_experiment(prepared$snapshot, suite_strategy, features = suite_features(),
    asset_state = suite_state(), opening = ledgr_opening(cash = opening_cash),
    cost_model = ledgr_cost_zero(), risk_chain = ledgr_risk_none())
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
    qty = ifelse(f$side == "BUY", f$qty, -f$qty), price = f$price, fee = f$fee,
    recording_pulse = f$recording_pulse_ts_utc)
  holdings <- suite_holdings(fills, equity$ts_utc, prepared$ids)
  list(fills = fills, equity = equity[c("ts_utc", "cash", "equity")], holdings = holdings,
    closed_trades = data.frame(close_ts_utc = f$ts_utc[f$action == "CLOSE"],
      realized_pnl = f$realized_pnl[f$action == "CLOSE"]),
    scores = if (trace) suite_trace(prepared, bt, holdings, opening_cash),
    conditions = conditions, run_id = bt$run_id)
}

# Lifecycle evidence for one finished run, read after the clocks stop.
suite_identity <- function(prepared, run_id) {
  info <- ledgr_run_info(prepared$snapshot, run_id)
  data.frame(run_id = run_id, status = info$status, pulse_count = info$pulse_count,
    snapshot_hash = info$snapshot_hash, config_hash = info$config_hash, ledgr_version = info$ledgr_version)
}

# Full recovery is an untimed correctness check, after both native arms finish.
suite_validate_terminal <- function(prepared, native) {
  db <- prepared$snapshot$db_path
  clone <- tempfile("recovery_check_", tmpdir = dirname(db), fileext = ".duckdb")
  stopifnot(file.copy(db, clone))
  con <- ledgr_db_init(clone)
  on.exit({DBI::dbDisconnect(con, shutdown = TRUE); unlink(clone)}, add = TRUE)
  rebuilt <- ledgr_state_reconstruct(native$identity$run_id, con)$positions
  last <- tail(native$holdings, length(prepared$ids))
  qty <- last$qty[match(rebuilt$instrument_id, last$instrument_id)]
  stopifnot(identical(as.numeric(qty), as.numeric(rebuilt$qty)))
}
