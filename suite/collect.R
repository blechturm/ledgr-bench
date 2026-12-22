# After an engine's timed runs on one workload: require that every completed
# process did the planned work and reproduced the qualified results, then
# gather its clocks, memory and lifecycle evidence. Never times.
file <- sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE)[1L])
here <- dirname(normalizePath(file, winslash = "/"))
source(file.path(here, "../dense/native.R"))
source(file.path(here, "records.R"), chdir = TRUE)
root <- dense_arg("root")
engine <- dense_arg("engine")
workload <- dense_arg("workload")
expected <- dense_arg("control")
runs <- as.integer(dense_arg("runs"))
completed <- as.integer(strsplit(dense_arg("completed"), ",", fixed = TRUE)[[1L]])
# The token the launcher gave each of those processes, in the same order.
launches <- strsplit(dense_arg("launches"), ",", fixed = TRUE)[[1L]]
stopifnot(length(completed) == length(launches), !anyDuplicated(launches), !anyDuplicated(completed))
bars <- read.csv(dense_arg("input"))
pulses <- length(unique(bars$ts_utc))
phases_required <- c("startup", "import", "input", "preparation", "cold", "retained", "warm", "validation")
# A durable ledgr run, of whatever version, leaves a run record; a sweep does not.
durable <- startsWith(engine, "ledgr") && !suite_reduced(engine)
book_columns <- c("iteration", "run_id", "financial_identical", if (durable) c("status", "pulse_count"))
memory_columns <- c("phase", "rss_kb", "peak_kb", "children")

# One process's evidence, as read from its folder.
evidence <- function(run) {
  clocks <- jsonlite::fromJSON(file.path(run, "timing.json"), simplifyVector = FALSE)
  arms <- vapply(clocks, function(arm) arm$arm, "")
  list(clocks = clocks, arms = arms,
    books = lapply(stats::setNames(arms, arms), function(arm) read.csv(file.path(run, paste0(arm, "_books.csv")))),
    native = lapply(stats::setNames(arms, arms), function(arm) suite_read(run, arm, engine)),
    memory = read.csv(file.path(run, "memory.csv")))
}
# A field an arm does not have is missing, not zero.
field <- function(clocks, name) vapply(clocks, function(arm) {
  value <- arm[[name]]
  if (is.numeric(value) && length(value) == 1L) as.numeric(value) else NA_real_
}, 0)
# A table has every required column, at least one row and no missing value.
whole <- function(x, columns) all(columns %in% names(x)) && nrow(x) > 0L && !anyNA(x[columns])
# Why a process's evidence is not a timing of the planned work; "" when it is.
refusal <- function(e, launch) {
  if (!identical(e$arms, c("cold", "warm"))) return("the arms are not cold then warm")
  clock <- field(e$clocks, "clock_sec")
  if (!all(is.finite(clock)) || !all(clock > 0)) return("a clock is not a positive number")
  if (!all(vapply(e$clocks, function(arm) identical(arm$launch, launch), logical(1L))))
    return("the clocks are not those of the process the launcher started")
  if (!identical(field(e$clocks, "completed"), rep(as.numeric(runs), 2L)) ||
    !identical(field(e$clocks, "requested"), rep(as.numeric(runs), 2L)))
    return("an arm did not complete the planned number of runs")
  ids <- character()
  for (arm in e$arms) {
    book <- e$books[[arm]]
    planned <- paste0("suite_", arm, if (runs > 1L) sprintf("_%04d", seq_len(runs)) else "")
    if (!whole(book, book_columns)) return(paste("the", arm, "book lacks a required column or value"))
    if (nrow(book) != runs || !identical(as.integer(book$iteration), seq_len(runs)))
      return(paste("the", arm, "book does not list the planned runs"))
    if (!identical(as.character(book$run_id), planned)) return(paste("the", arm, "runs are not the planned fresh runs"))
    if (!all(as.logical(book$financial_identical))) return(paste("the", arm, "runs differ from each other"))
    if (durable && (!all(book$status == "DONE") || !all(book$pulse_count == pulses)))
      return(paste("a", arm, "run did not finish every pulse"))
    native <- e$native[[arm]]
    # An R capture names its arm in a field, a Python capture in a one-cell table.
    written_by <- if (is.data.frame(native$arm)) as.character(native$arm$arm) else native$arm
    if (!identical(written_by, arm)) return(paste("the", arm, "capture was not written by the", arm, "arm"))
    if (durable && !identical(as.character(native$run_id), planned[runs]))
      return(paste("the", arm, "capture is not the", arm, "arm's last run"))
    # A sweep has no run record. Its own account of the captured call is one
    # finished candidate; the arm's other calls must have equal outputs.
    if (suite_reduced(engine) && !suite_sweep_done(native))
      return(paste("the", arm, "sweep did not finish its one candidate"))
    if (!identical(suite_control(native, bars, engine), expected))
      return(paste("the", arm, "results differ from the qualified results"))
    ids <- c(ids, as.character(book$run_id))
  }
  if (anyDuplicated(ids)) return("a run was counted twice")
  m <- e$memory
  if (!whole(m, memory_columns) || !all(phases_required %in% m$phase) || !all(is.finite(m$rss_kb)) ||
    !all(is.finite(m$peak_kb)) || !all(m$peak_kb >= m$rss_kb) || !all(m$children == 0L))
    return("the memory rows are incomplete or show a child process")
  ""
}

timings <- memory <- lifecycle <- list()
for (i in seq_along(completed)) {
  repetition <- completed[i]
  run <- file.path(root, sprintf("rep_%02d", repetition))
  e <- evidence(run)
  why <- refusal(e, launches[i])
  if (nzchar(why)) stop("REFUSED repetition ", repetition, ": ", why)
  # The checks must be able to fail. Each of these is the evidence above with
  # one thing wrong.
  wrong <- list("a short arm" = e, "a repeated run" = e, "a capture from the other arm" = e, "a changed fill" = e,
    "a book without its checks" = e, "memory rows without figures" = e)
  wrong[["a short arm"]]$books$warm <- e$books$warm[-1L, , drop = FALSE]
  wrong[["a repeated run"]]$books$warm$run_id <- e$books$cold$run_id
  wrong[["a capture from the other arm"]]$native$warm <- e$native$cold
  if (suite_reduced(engine)) wrong[["a changed fill"]]$native$cold$closed_trades$realized_pnl[1L] <-
    e$native$cold$closed_trades$realized_pnl[1L] + 1 else
    wrong[["a changed fill"]]$native$cold$fills$qty[1L] <- e$native$cold$fills$qty[1L] + 1
  wrong[["a book without its checks"]]$books$cold <- e$books$cold[c("iteration", "run_id")]
  wrong[["memory rows without figures"]]$memory <- e$memory["phase"]
  if (suite_reduced(engine)) {
    wrong[["a sweep that did not finish"]] <- e
    wrong[["a sweep that did not finish"]]$native$warm$status <- "FAILED"
  }
  missed <- names(wrong)[!vapply(wrong, function(bad) nzchar(refusal(bad, launches[i])), logical(1L))]
  # Another process's folder offered as this one must be refused too.
  if (!nzchar(refusal(e, paste0(launches[i], "0")))) missed <- c(missed, "another process's evidence")
  if (length(missed)) stop("the checks did not refuse: ", paste(missed, collapse = "; "))
  timings[[run]] <- data.frame(workload = workload, engine = engine, repetition = repetition, arm = e$arms,
    runs = field(e$clocks, "completed"), clock_sec = field(e$clocks, "clock_sec"),
    startup_sec = field(e$clocks, "startup_sec"), import_sec = field(e$clocks, "import_sec"),
    input_sec = field(e$clocks, "input_sec"), preparation_sec = field(e$clocks, "preparation_sec"),
    iteration_sec = field(e$clocks, "iteration_sec"), launch = launches[i])
  memory[[run]] <- data.frame(workload = workload, engine = engine, repetition = repetition, e$memory)
  lifecycle[[run]] <- do.call(rbind, lapply(e$arms, function(arm) data.frame(workload = workload, engine = engine,
    repetition = repetition, arm = arm, runs = nrow(e$books[[arm]]),
    first_run = e$books[[arm]]$run_id[1L], last_run = e$books[[arm]]$run_id[runs],
    control = suite_control(e$native[[arm]], bars, engine))))
}
write.csv(do.call(rbind, timings), file.path(root, "timings.csv"), row.names = FALSE)
write.csv(do.call(rbind, memory), file.path(root, "memory.csv"), row.names = FALSE)
write.csv(do.call(rbind, lifecycle), file.path(root, "lifecycle.csv"), row.names = FALSE)
cat("COLLECTED ", workload, " ", engine, ": ", length(completed), " processes did the planned work\n", sep = "")
