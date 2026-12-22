# After an engine's timed runs on one workload: require that every run
# reproduced the qualified results, then gather its clocks and memory.
file <- sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE)[1L])
here <- dirname(normalizePath(file, winslash = "/"))
source(file.path(here, "../dense/native.R"))
source(file.path(here, "records.R"), chdir = TRUE)
root <- dense_arg("root")
engine <- dense_arg("engine")
workload <- dense_arg("workload")
expected <- dense_arg("control")
bars <- read.csv(dense_arg("input"))
runs <- sort(list.files(root, pattern = "^rep_[0-9]+$", full.names = TRUE))
stopifnot(length(runs) > 0L)
timings <- memory <- list()
for (run in runs) {
  repetition <- as.integer(sub("^rep_", "", basename(run)))
  clocks <- jsonlite::fromJSON(file.path(run, "timing.json"), simplifyVector = FALSE)
  # A field an arm does not have is missing, not zero.
  field <- function(name) vapply(clocks, function(arm) {
    value <- arm[[name]]
    if (is.numeric(value) && length(value) == 1L) as.numeric(value) else NA_real_
  }, 0)
  arms <- vapply(clocks, function(arm) arm$arm, "")
  stopifnot(identical(arms, c("cold", "warm")), all(field("clock_sec") > 0),
    identical(field("completed"), field("requested")))
  # A timed run that did not produce the qualified results is not a timing of them.
  for (arm in arms) if (!identical(suite_control(suite_read(run, arm, engine), bars, engine), expected))
    stop("RESULTS DIFFER from the qualified ones: ", basename(run), " ", arm)
  timings[[run]] <- data.frame(workload = workload, engine = engine, repetition = repetition, arm = arms,
    runs = field("completed"), clock_sec = field("clock_sec"), startup_sec = field("startup_sec"),
    import_sec = field("import_sec"), input_sec = field("input_sec"),
    preparation_sec = field("preparation_sec"), iteration_sec = field("iteration_sec"))
  phases <- read.csv(file.path(run, "memory.csv"))
  stopifnot(all(phases$children == 0L))
  memory[[run]] <- data.frame(workload = workload, engine = engine, repetition = repetition, phases)
}
write.csv(do.call(rbind, timings), file.path(root, "timings.csv"), row.names = FALSE)
write.csv(do.call(rbind, memory), file.path(root, "memory.csv"), row.names = FALSE)
cat("COLLECTED ", workload, " ", engine, ": ", length(runs), " runs reproduce the qualified results\n", sep = "")
