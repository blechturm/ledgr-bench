# Compare a replay of a record with the record itself, engine by engine.
# Exact means identical economic outputs. Within bounds means identical
# decisions, fills, quantities and holdings, with prices, balances and
# averages inside the plan's bounds. Never times.
file <- sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE)[1L])
here <- dirname(normalizePath(file, winslash = "/"))
source(file.path(here, "../dense/native.R"))
source(file.path(here, "records.R"), chdir = TRUE)

suite_same_engine <- function(expected, actual, bars, engine) {
  u <- 2^-53
  gamma <- function(k) k * u / (1 - k * u)
  within <- function(a, b, A) all(abs(a - b) <= A + 8 * u * pmax(abs(a), abs(b)), na.rm = TRUE)
  e <- suite_financial(expected, bars, engine)
  a <- suite_financial(actual, bars, engine)
  keys <- c("ts_utc", "instrument_id", "qty")
  fills <- identical(e$fills[keys], a$fills[keys])
  holdings <- identical(e$holdings, a$holdings)
  se <- expected$scores
  sa <- actual$scores
  values <- function(x) as.matrix(x[c("fast", "slow")])
  above <- function(x) is.finite(x$fast) & is.finite(x$slow) & x$fast > x$slow
  mask <- identical(se[c("ts_utc", "instrument_id")], sa[c("ts_utc", "instrument_id")]) &&
    identical(is.na(values(se)), is.na(values(sa)))
  # An engine states its decisions as targets, as entry and exit marks, or as intent.
  decisions <- mask && identical(above(se), above(sa)) && identical(se$target, sa$target) &&
    identical(se$enter, sa$enter) && identical(se$exit, sa$exit) && identical(expected$intent, actual$intent)
  score_bound <- gamma(8 * length(unique(bars$ts_utc)) + 64) * max(1, abs(bars$close))
  held <- max(rowsum(as.numeric(e$holdings > 0), bars$ts_utc))
  magnitude <- 1e7 + sum(abs(e$fills$qty * e$fills$price)) + sum(abs(e$fills$fee)) +
    max(abs(e$equity$equity - e$equity$cash))
  balance_bound <- gamma(8 * nrow(e$fills) + 8 * held + 64) * magnitude
  balance <- function(x) as.matrix(x$equity[c("cash", "equity")])
  # Exact means the same results and the same decisions, not the results alone.
  data.frame(engine = engine,
    exact = identical(suite_control(expected, bars, engine), suite_control(actual, bars, engine)) &&
      identical(suite_decision_control(expected), suite_decision_control(actual)),
    decisions = decisions, fills_and_quantities = fills, holdings = holdings,
    averages_within = mask && within(values(se), values(sa), score_bound),
    prices_within = fills && within(e$fills$price, a$fills$price, 8 * u),
    balances_within = identical(dim(balance(e)), dim(balance(a))) && within(balance(e), balance(a), balance_bound),
    max_price_difference = if (fills) max(abs(e$fills$price - a$fills$price)) else NA_real_,
    max_balance_difference = if (identical(dim(balance(e)), dim(balance(a)))) max(abs(balance(e) - balance(a))) else NA_real_)
}
suite_verdict <- function(row) if (row$exact) "exact" else
  if (all(unlist(row[c("decisions", "fills_and_quantities", "holdings", "averages_within",
    "prices_within", "balances_within")]))) "within bounds" else "different"

recorded <- dense_arg("recorded")
replay <- dense_arg("replay")
bars <- read.csv(dense_arg("input"))
rows <- lapply(strsplit(dense_arg("engines", "ledgr,pmwr"), ",", fixed = TRUE)[[1L]], function(engine) {
  expected <- suite_read(file.path(recorded, engine), "cold", engine)
  actual <- suite_read(file.path(replay, engine), "cold", engine)
  row <- suite_same_engine(expected, actual, bars, engine)
  row$verdict <- suite_verdict(row)
  # The comparison must be able to fail, in both of its grades.
  last_bit <- nudged <- expected
  last_bit$fills$price[1L] <- last_bit$fills$price[1L] * (1 + 2^-52)
  nudged$fills$price[1L] <- nudged$fills$price[1L] * (1 + 1e-9)
  changed <- expected
  changed$fills$qty[1L] <- changed$fills$qty[1L] + 1
  # A changed decision with unchanged fills and balances must not pass.
  decided <- expected
  stated <- intersect(c("target", "enter"), names(decided$scores))
  if (length(stated)) decided$scores[[stated[1L]]][1L] <- decided$scores[[stated[1L]]][1L] + 1 else
    decided$intent$target[1L] <- decided$intent$target[1L] + 1
  stopifnot(identical(suite_verdict(suite_same_engine(expected, decided, bars, engine)), "different"),
    identical(suite_verdict(suite_same_engine(expected, expected, bars, engine)), "exact"),
    identical(suite_verdict(suite_same_engine(expected, last_bit, bars, engine)), "within bounds"),
    identical(suite_verdict(suite_same_engine(expected, nudged, bars, engine)), "different"),
    identical(suite_verdict(suite_same_engine(expected, changed, bars, engine)), "different"))
  row
})
rows <- do.call(rbind, rows)
write.csv(rows, file.path(dense_arg("out"), "replay_comparison.csv"), row.names = FALSE)
cat("REPLAY ", paste(rows$engine, rows$verdict, collapse = "; "), "\n", sep = "")
