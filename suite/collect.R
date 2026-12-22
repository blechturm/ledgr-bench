# After an engine's timed runs on one workload: require that every completed
# run did the planned work and reproduced the qualified results, then gather
# its clocks, memory and lifecycle evidence. Never times.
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
bars <- read.csv(dense_arg("input"))
pulses <- length(unique(bars$ts_utc))
phases_required <- c("startup", "import", "input", "preparation", "cold", "retained", "warm", "validation")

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
# Why a process's evidence is not a timing of the planned work; "" when it is.
refusal <- function(e) {
  if (!identical(e$arms, c("cold", "warm"))) return("the arms are not cold then warm")
  if (!all(field(e$clocks, "clock_sec") > 0)) return("a clock is not positive")
  if (!all(field(e$clocks, "completed") == runs) || !all(field(e$clocks, "requested") == runs))
    return("an arm did not complete the planned number of runs")
  ids <- character()
  for (arm in e$arms) {
    book <- e$books[[arm]]
    planned <- paste0("suite_", arm, if (runs > 1L) sprintf("_%04d", seq_len(runs)) else "")
    if (nrow(book) != runs || !identical(as.integer(book$iteration), seq_len(runs)))
      return(paste("the", arm, "book does not list the planned runs"))
    if (!identical(as.character(book$run_id), planned)) return(paste("the", arm, "runs are not the planned fresh runs"))
    if (!all(as.logical(book$financial_identical))) return(paste("the", arm, "runs differ from each other"))
    if (engine == "ledgr" && (!all(book$status == "DONE") || !all(book$pulse_count == pulses)))
      return(paste("a", arm, "run did not finish every pulse"))
    if (engine == "ledgr" && !identical(as.character(e$native[[arm]]$identity$run_id), planned[runs]))
      return(paste("the", arm, "capture is not the", arm, "arm's last run"))
    if (!identical(suite_control(e$native[[arm]], bars, engine), expected))
      return(paste("the", arm, "results differ from the qualified results"))
    ids <- c(ids, as.character(book$run_id))
  }
  if (anyDuplicated(ids)) return("a run was counted twice")
  m <- e$memory
  if (!all(phases_required %in% m$phase) || !all(is.finite(m$rss_kb)) || !all(is.finite(m$peak_kb)) ||
    !all(m$peak_kb >= m$rss_kb) || !all(m$children == 0L)) return("the memory rows are incomplete or show a child process")
  ""
}

timings <- memory <- lifecycle <- list()
for (repetition in completed) {
  run <- file.path(root, sprintf("rep_%02d", repetition))
  e <- evidence(run)
  why <- refusal(e)
  if (nzchar(why)) stop("REFUSED repetition ", repetition, ": ", why)
  # The checks must be able to fail: a short arm, a repeated run, a capture
  # from the wrong arm, and a changed fill.
  short <- e
  short$books$warm <- short$books$warm[-1L, , drop = FALSE]
  repeated <- e
  repeated$books$warm$run_id <- repeated$books$cold$run_id
  swapped <- e
  swapped$native$warm <- e$native$cold
  changed <- e
  changed$native$cold$fills$qty[1L] <- changed$native$cold$fills$qty[1L] + 1
  stopifnot(nzchar(refusal(short)), nzchar(refusal(repeated)), nzchar(refusal(changed)),
    engine != "ledgr" || nzchar(refusal(swapped)))
  timings[[run]] <- data.frame(workload = workload, engine = engine, repetition = repetition, arm = e$arms,
    runs = field(e$clocks, "completed"), clock_sec = field(e$clocks, "clock_sec"),
    startup_sec = field(e$clocks, "startup_sec"), import_sec = field(e$clocks, "import_sec"),
    input_sec = field(e$clocks, "input_sec"), preparation_sec = field(e$clocks, "preparation_sec"),
    iteration_sec = field(e$clocks, "iteration_sec"))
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
