# Qualify ledgr against one peer on one workload from their native captures.
# Checks each engine's lifecycle, then labels the pair. Never times.
file <- sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE)[1L])
here <- dirname(normalizePath(file, winslash = "/"))
source(file.path(here, "../dense/native.R"))
source(file.path(here, "records.R"), chdir = TRUE)
out <- dense_arg("out")
shape <- dense_arg("shape")
stopifnot(dir.exists(out))
bars <- read.csv(dense_arg("input"))
# The input is the workload its name says: every instrument at every pulse, once.
size <- as.integer(strsplit(sub("_N[0-9]+$", "", shape), "x", fixed = TRUE)[[1L]])
stopifnot(length(size) == 2L, !anyNA(size), length(unique(bars$instrument_id)) == size[1L],
  length(unique(bars$ts_utc)) == size[2L], nrow(bars) == prod(size),
  !anyDuplicated(bars[c("instrument_id", "ts_utc")]))
peer <- dense_arg("peer")
directories <- stats::setNames(c(dense_arg("ledgr"), dense_arg("peer-outputs")), c("ledgr", peer))
native <- list()
controls <- list()
for (engine in names(directories)) {
  cold <- suite_read(directories[[engine]], "cold", engine)
  warm <- suite_read(directories[[engine]], "warm", engine)
  # Averages and decision targets are read in the cold run only.
  reduced <- suite_reduced(engine)
  # A sweep's own account of its call: one candidate, finished. Checked here,
  # outside the clocks.
  if (reduced) stopifnot(suite_sweep_done(cold), suite_sweep_done(warm))
  fields <-Reduce(intersect, list(if (reduced) c("equity", "closed_trades") else c("fills", "equity", "holdings", "scores", "intent"),
    names(cold)[!vapply(cold, is.null, logical(1L))], names(warm)[!vapply(warm, is.null, logical(1L))]))
  # A second, independent run in the same process must reproduce the first.
  diff <- dense_diff(cold[fields], warm[fields], engine)
  write.csv(diff, file.path(out, paste0(engine, "_cold_warm_diff.csv")), row.names = FALSE)
  control <- suite_control(cold, bars, engine)
  stopifnot(nrow(diff) == 0L, identical(control, suite_control(warm, bars, engine)))
  # The checks must be able to fail: one changed fill, equity untouched.
  bad <- cold
  if (reduced) bad$closed_trades$realized_pnl[1L] <- bad$closed_trades$realized_pnl[1L] + 1 else
    bad$fills$qty[1L] <- bad$fills$qty[1L] + 1
  gut <- dense_diff(cold[fields], bad[fields], engine)
  stopifnot(identical(cold$equity, bad$equity), nrow(gut) > 0L,
    !identical(control, suite_control(bad, bars, engine)))
  write.csv(gut, file.path(out, paste0(engine, "_changed_fill_check.csv")), row.names = FALSE)
  native[[engine]] <- cold
  controls[[engine]] <- data.frame(shape = shape, engine = engine, fills = if (reduced) NA_integer_ else nrow(cold$fills),
    pulses = nrow(cold$equity), final_cash = if (reduced) NA_real_ else tail(cold$equity$cash, 1L),
    final_equity = tail(cold$equity$equity, 1L), control = control,
    decisions_control = suite_decision_control(cold))
  # The decision hash must be able to fail too: one changed decision, wherever
  # this engine states its decisions. A reduced-output run states none.
  if (reduced) next
  bad <- cold
  stated <- intersect(c("target", "enter"), names(bad$scores))
  if (length(stated)) bad$scores[[stated[1L]]][1L] <- bad$scores[[stated[1L]]][1L] + 1 else
    bad$intent$target[1L] <- bad$intent$target[1L] + 1
  stopifnot(!identical(suite_decision_control(bad), suite_decision_control(cold)),
    identical(suite_control(bad, bars, engine), control))
}
comparison <- data.frame(shape = shape, reference = "ledgr", engine = peer,
  if (suite_reduced(peer)) suite_compare_reduced(native$ledgr, native[[peer]], bars) else
    suite_compare(native$ledgr, native[[peer]], bars, peer))
comparison$ratio_admissible <- comparison$agreement == "same trades and balances"
controls <- do.call(rbind, controls)
controls$final_cash <- ifelse(is.na(controls$final_cash), NA_character_, sprintf("%.17g", controls$final_cash))
controls$final_equity <- sprintf("%.17g", controls$final_equity)
write.csv(controls, file.path(out, "controls.csv"), row.names = FALSE)
write.csv(comparison, file.path(out, "comparison.csv"), row.names = FALSE)
cat("QUALIFIED ", shape, ": ", comparison$agreement, " (", comparison$reason, ")\n", sep = "")
