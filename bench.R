# ledgr-bench entry point. Runs inside the image built from docker/Dockerfile:
#
#   Rscript bench.R inputs    --ledgr=<tag|branch|commit> --workload=<name>
#   Rscript bench.R qualify   --ledgr=<tag|branch|commit> --workload=<name>
#   Rscript bench.R measure   --ledgr=<tag|branch|commit> --workload=<name,name> --run=release|development
#   Rscript bench.R reproduce --record=records/<id>
#
# --ledgr-archive=<file> takes a `git archive` of a ledgr commit instead of
# fetching one. See DESIGN.md for what a record promises.
options(timeout = 900, warn = 1)
script <- sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE)[1L])
home <- dirname(normalizePath(script, winslash = "/"))
command <- commandArgs(TRUE)[1L]
arg <- function(name, default = NULL) {
  prefix <- paste0("--", name, "=")
  hit <- commandArgs(TRUE)[startsWith(commandArgs(TRUE), prefix)]
  if (length(hit) > 1L) stop("duplicate argument: ", name)
  if (length(hit)) substring(hit, nchar(prefix) + 1L) else default
}
sha256 <- function(file) unname(tools::sha256sum(file))
# Hash of a text file with CR removed, so a Windows checkout hashes the same.
sha256_text <- function(file) {
  bytes <- readBin(file, "raw", file.size(file))
  temp <- tempfile()
  on.exit(unlink(temp))
  writeBin(bytes[bytes != as.raw(13L)], temp)
  sha256(temp)
}
repository <- "blechturm/ledgr"
workloads <- list(
  "12x90" = list(input = "12x90", lane = "dense", iterations = 1L),
  "10x7200" = list(input = "10x7200", lane = "scaling", iterations = 1L),
  "1166x252" = list(input = "1166x252", lane = "scaling", iterations = 1L),
  "20x23400" = list(input = "20x23400", lane = "scaling", iterations = 1L),
  "12x90_N100" = list(input = "12x90", lane = "dense", iterations = 100L))

# The image must be the one the lock file describes.
check_environment <- function() {
  lock_file <- file.path(home, "docker", "packages.lock.csv")
  lock <- utils::read.csv(lock_file, colClasses = "character")
  observed_file <- "/opt/ledgr-bench/packages.observed.csv"
  if (!nrow(lock)) stop("docker/packages.lock.csv is empty")
  if (!file.exists(observed_file)) stop("not running in the ledgr-bench image")
  observed <- utils::read.csv(observed_file, colClasses = "character")
  installed <- utils::installed.packages()
  if (!identical(lock, observed) ||
    !identical(unname(installed[lock$package, "Version"]), lock$version)) {
    stop("the image's packages do not match docker/packages.lock.csv")
  }
  # A container cannot name its own image, so the image is its recipe, its lock
  # file and the identifier its launcher declares.
  recipe <- c("docker/Dockerfile", "docker/install.R", "docker/packages.lock.csv")
  parts <- tempfile()
  on.exit(unlink(parts))
  writeLines(c(vapply(recipe, function(file) sha256_text(file.path(home, file)), ""), arg("image", "undeclared")), parts)
  list(image_key = sha256(parts), lock_sha256 = sha256_text(lock_file), snapshot = unique(lock$snapshot),
    r = R.version.string, platform = R.version$platform,
    os = utils::sessionInfo()$running,
    base_image = sub("^FROM ", "", grep("^FROM ", readLines(file.path(home, "docker", "Dockerfile")), value = TRUE)))
}

# A `git archive` carries its commit in the first header block.
archive_commit <- function(file) {
  con <- gzfile(file, "rb")
  on.exit(close(con))
  head <- readBin(con, "raw", 1024L)
  text <- rawToChar(head[head != as.raw(0L)])
  hit <- regmatches(text, regexpr("comment=[0-9a-f]{40}", text))
  if (!length(hit)) stop("the ledgr archive names no commit: ", file)
  sub("comment=", "", hit)
}
github_commit <- function(ref) {
  file <- tempfile()
  ok <- tryCatch(utils::download.file(
    paste0("https://api.github.com/repos/", repository, "/commits/", utils::URLencode(ref, reserved = TRUE)),
    file, quiet = TRUE, headers = c(Accept = "application/vnd.github.sha")) == 0L,
    error = function(e) FALSE, warning = function(w) FALSE)
  if (!ok) return(NA_character_)
  sha <- readLines(file, warn = FALSE)
  if (length(sha) == 1L && grepl("^[0-9a-f]{40}$", sha)) sha else NA_character_
}

# Resolve the requested name once, fetch exactly that commit, build and
# install it into a library keyed by commit and lock file.
setup_ledgr <- function(environment, cache, requested = arg("ledgr"), archive = arg("ledgr-archive")) {
  if (is.null(archive)) {
    if (is.null(requested)) stop("give --ledgr=<tag|branch|commit> or --ledgr-archive=<file>")
    commit <- github_commit(requested)
    if (is.na(commit)) stop("cannot resolve ledgr ref on GitHub: ", requested)
    archive <- file.path(cache, paste0("ledgr-", commit, ".tar.gz"))
    if (!file.exists(archive)) utils::download.file(
      paste0("https://github.com/", repository, "/archive/", commit, ".tar.gz"), archive,
      quiet = TRUE, mode = "wb")
    source <- paste0("https://github.com/", repository)
    public <- TRUE
  } else {
    commit <- archive_commit(archive)
    source <- "local archive"
    public <- identical(github_commit(commit), commit)
    if (is.null(requested)) requested <- commit
  }
  if (!identical(archive_commit(archive), commit)) stop("the ledgr archive is not commit ", commit)
  library <- file.path(cache, "lib", paste0(commit, "-", substr(environment$image_key, 1L, 12L)))
  marker <- file.path(library, "ledgr", "bench_commit")
  if (!file.exists(marker)) {
    build <- tempfile("ledgr_build_")
    dir.create(build)
    dir.create(library, recursive = TRUE, showWarnings = FALSE)
    utils::untar(archive, exdir = build)
    log <- file.path(cache, paste0("install-", commit, ".log"))
    status <- system2(file.path(R.home("bin"), "R"), c("CMD", "INSTALL", "--no-docs",
      paste0("--library=", library), file.path(build, list.files(build)[1L])), stdout = log, stderr = log)
    if (status != 0L) {
      writeLines(utils::tail(readLines(log), 30L))
      stop("ledgr ", commit, " does not build in this image")
    }
    writeLines(commit, marker)
    unlink(build, recursive = TRUE)
  }
  stopifnot(identical(readLines(marker), commit))
  list(requested = requested, commit = commit, source = source, public = public,
    archive_sha256_observed = sha256(archive), library = library,
    version = as.character(utils::packageVersion("ledgr", lib.loc = library)))
}

input_path <- function(name) file.path(home, "inputs", paste0(name, ".csv"))
# An input is its committed hash. A committed file is read. A file too large
# to commit is made again by its recorded recipe and producer, and is refused
# unless its bytes hash to the committed value.
# `tree` is the harness whose hash list, producer note and recipe are used: this
# one, or the archived one a replay runs. The cache is addressed by hash.
input_file <- function(name, environment, cache, tree = home) {
  sums <- readLines(file.path(tree, "inputs", "SHA256SUMS"))
  expected <- sub(" .*$", "", sums[sub("^[0-9a-f]+ +", "", sums) == paste0(name, ".csv")])
  if (length(expected) != 1L) stop("input ", name, ".csv is not in inputs/SHA256SUMS")
  file <- file.path(tree, "inputs", paste0(name, ".csv"))
  source <- "file in the checkout"
  if (!file.exists(file)) {
    file <- file.path(cache, "inputs", paste0(expected, ".csv"))
    source <- "made again from its recipe"
  }
  if (!file.exists(file)) {
    made <- jsonlite::fromJSON(file.path(tree, "inputs", paste0(name, ".producer.json")))
    producer <- setup_ledgr(environment, cache, requested = made$producer$commit, archive = NULL)
    fresh <- file.path(tempfile("input_"), paste0(name, ".csv"))
    status <- system2(rscript, c("--vanilla", shQuote(file.path(tree, made$recipe)), shQuote(producer$library),
      name, if (identical(made$transform, "scaling")) "scaling" else "plain", shQuote(fresh)))
    if (status != 0L || !file.exists(fresh)) stop("input ", name, ".csv could not be made again")
    if (!identical(sha256(fresh), expected)) stop("input ", name,
      ".csv made again on this machine does not match inputs/SHA256SUMS")
    dir.create(dirname(file), recursive = TRUE, showWarnings = FALSE)
    stopifnot(file.copy(fresh, file))
  }
  if (!identical(sha256(file), expected)) stop("input ", name, ".csv does not match inputs/SHA256SUMS")
  list(path = file, sha256 = expected, source = source)
}

cpu <- function() {
  info <- readLines("/proc/cpuinfo")
  field <- function(key) sub("^[^:]*: *", "", grep(paste0("^", key, "\\s*:"), info, value = TRUE)[1L])
  flags <- sort(strsplit(field("flags"), " ", fixed = TRUE)[[1L]])
  temp <- tempfile()
  on.exit(unlink(temp))
  writeLines(flags, temp)
  list(model = field("model name"), flags_sha256 = sha256(temp), flags = paste(flags, collapse = " "),
    logical_cpus = length(grep("^processor\\s*:", info)),
    memory_kb = as.numeric(gsub("[^0-9]", "", grep("^MemTotal", readLines("/proc/meminfo"), value = TRUE))),
    kernel = system("uname -r", intern = TRUE))
}
settings <- c(TZ = "UTC", OMP_NUM_THREADS = "1", OPENBLAS_NUM_THREADS = "1", MKL_NUM_THREADS = "1")
harness_files <- function() sort(c("bench.R", "suite/run.R", "suite/ledgr.R", "suite/r_peers/pmwr.R",
  "suite/qualify.R", "suite/records.R", "suite/geometry.R", "suite/memory.R", "suite/memory_check.R",
  "suite/collect.R", "suite/replay.R", "dense/native.R", "dense/recipes.R", "suite/plan_pmwr_slice.md",
  "docker/Dockerfile", "docker/install.R", "docker/packages.lock.csv"))
# What cannot be verified from inside the container is declared by whoever
# launches it, and a record that depends on a declaration is not a reference.
harness <- function() list(repository = "https://github.com/blechturm/ledgr-bench",
  commit = arg("harness-commit", NA_character_), commit_is = "declared by the launcher",
  uncommitted_changes = arg("harness-dirty", NA_character_),
  files = lapply(stats::setNames(harness_files(), harness_files()),
    function(file) sha256_text(file.path(home, file))))
write_json <- function(x, file) jsonlite::write_json(x, file, auto_unbox = TRUE, pretty = TRUE,
  digits = NA, null = "null", na = "null")

if (!command %in% c("inputs", "qualify", "measure", "reproduce")) stop("commands: inputs, qualify, measure, reproduce")
do.call(Sys.setenv, as.list(settings))
environment <- check_environment()
cache <- arg("cache", "/tmp/ledgr-bench")
dir.create(cache, recursive = TRUE, showWarnings = FALSE)
rscript <- file.path(R.home("bin"), "Rscript")

if (command == "reproduce") {
  # Replay a record from its manifest: the harness and ledgr are fetched by
  # the commits it names, never by a name or a current default.
  recorded <- normalizePath(arg("record"), winslash = "/")
  manifest <- jsonlite::fromJSON(file.path(recorded, "manifest.json"), simplifyVector = FALSE)
  stopifnot(identical(manifest$schema, 1L), identical(manifest$mode, "qualify"),
    identical(manifest$status, "complete"))
  if (!identical(manifest$environment$lock_sha256, environment$lock_sha256))
    stop("this image is not the environment the record was made in")
  commit <- manifest$harness$commit
  archive <- arg("harness-archive", file.path(cache, paste0("ledgr-bench-", commit, ".tar.gz")))
  if (!file.exists(archive)) utils::download.file(
    paste0("https://github.com/blechturm/ledgr-bench/archive/", commit, ".tar.gz"), archive,
    quiet = TRUE, mode = "wb")
  stopifnot(identical(archive_commit(archive), commit))
  tree <- tempfile("harness_")
  dir.create(tree)
  utils::untar(archive, exdir = tree)
  old <- file.path(tree, list.files(tree)[1L])
  # The record's file hashes now prove the commit its launcher only declared.
  for (file in names(manifest$harness$files)) if (!identical(sha256_text(file.path(old, file)), manifest$harness$files[[file]]))
    stop("harness commit ", commit, " does not contain the recorded ", file)
  # The input comes from the archived harness: its hash list, producer note and
  # recipe, never this checkout's. It must hash as the record says.
  input <- file.path(old, manifest$workload$input)
  made <- input_file(sub("[.]csv$", "", basename(input)), environment, cache, tree = old)
  if (!identical(made$sha256, manifest$workload$input_sha256)) stop("the archived harness names another input than the record")
  if (!file.exists(input)) stopifnot(file.copy(made$path, input))
  # So does the comparison, where the archived harness has one.
  comparator <- if (file.exists(file.path(old, "suite", "replay.R"))) old else home
  out <- arg("out", tempfile("replay_"))
  if (file.exists(out)) stop("output exists and is never overwritten: ", out)
  dir.create(out, recursive = TRUE)
  status <- system2(rscript, c(shQuote(file.path(old, "bench.R")), "qualify",
    paste0("--ledgr=", manifest$ledgr$commit), paste0("--workload=", manifest$workload$name),
    "--id=replay", paste0("--records=", shQuote(out)), paste0("--cache=", shQuote(cache)),
    # A replay always computes again: an empty store, so nothing is reused.
    paste0("--payloads=", shQuote(tempfile("payloads_"))),
    paste0("--harness-commit=", commit), "--harness-dirty=false"))
  if (status != 0L) stop("the replayed run did not complete")
  if (all(file.exists(file.path(recorded, c("ledgr", "pmwr"), "cold_native.rds")))) {
    status <- system2(rscript, c("--vanilla", shQuote(file.path(comparator, "suite", "replay.R")),
      paste0("--recorded=", shQuote(recorded)), paste0("--replay=", shQuote(file.path(out, "replay"))),
      paste0("--input=", shQuote(input)), paste0("--out=", shQuote(out))))
    if (status != 0L) stop("the replay comparison failed")
    rows <- utils::read.csv(file.path(out, "replay_comparison.csv"))
  } else {
    # A large record keeps hashes of each engine's results and decisions, not
    # the outputs. Equal hashes prove an exact replay; unequal ones cannot be
    # graded. A record made before decisions were hashed proves results only.
    replayed <- utils::read.csv(file.path(out, "replay", "controls.csv"))
    same <- replayed$control == unlist(manifest$result$controls[replayed$engine])
    decided <- manifest$result$decision_controls
    if (!is.null(decided)) same <- same & replayed$decisions_control == unlist(decided[replayed$engine])
    rows <- data.frame(engine = replayed$engine, exact = same,
      verdict = ifelse(same, "exact", "not identical, and the record keeps no outputs to bound the difference"),
      covers = if (is.null(decided)) "results only: the record has no decision hash" else "results and decisions")
    utils::write.csv(rows, file.path(out, "replay_comparison.csv"), row.names = FALSE)
  }
  machine <- cpu()
  same_cpu <- identical(machine$model, manifest$cpu$model) && identical(machine$flags_sha256, manifest$cpu$flags_sha256)
  label <- utils::read.csv(file.path(out, "replay", "comparison.csv"))$agreement
  passed <- identical(label, manifest$result$agreement) &&
    (if (same_cpu) all(rows$verdict == "exact") else all(rows$verdict %in% c("exact", "within bounds")))
  write_json(list(schema = 1L, replays = manifest$id, created_utc = format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC"),
    harness_commit_verified = commit, ledgr_commit = manifest$ledgr$commit,
    same_cpu_as_record = same_cpu, required = if (same_cpu) "exact" else "exact or within bounds",
    engines = rows, label_recorded = manifest$result$agreement, label_replayed = label,
    cpu = machine[c("model", "flags_sha256", "logical_cpus", "memory_kb", "kernel")],
    passed = passed), file.path(out, "replay.json"))
  cat("replay of ", manifest$id, ": ", paste(rows$engine, rows$verdict, collapse = "; "),
    if (same_cpu) " on the recorded CPU" else " on a different CPU", "; label ", label,
    if (passed) " -- PASSED\n" else " -- FAILED\n", sep = "")
  quit(status = if (passed) 0L else 1L)
}
workload_name <- arg("workload")
chosen <- strsplit(workload_name, ",", fixed = TRUE)[[1L]]
if (!length(chosen) || !all(chosen %in% names(workloads))) stop("unknown workload: ", workload_name)
if (command != "measure" && length(chosen) != 1L) stop("only measure takes several workloads")
workload <- workloads[[chosen[1L]]]
ledgr <- setup_ledgr(environment, cache)
cat("ledgr", ledgr$version, "at", ledgr$commit, "\n")
site <- .libPaths()[1L]
machine <- cpu()
# An engine's outputs are decided by what this lists and by nothing else. They
# are computed once per identity, stored under its hash, and reused after that.
payloads <- arg("payloads", file.path(cache, "payloads"))
payload_files <- c("cold_native.rds", "warm_native.rds", "cold_books.csv", "warm_books.csv", "environment.txt")
# The image this runs in cannot name itself; its launcher declares it.
image <- arg("image", NA_character_)
# The options that decide what one engine process does. The same vector goes
# into the process's command line and into its identity.
launch_options <- function(name, trace) c("--workflow=durable",
  paste0("--iterations=", workloads[[name]]$iterations), paste0("--trace=", trace))
payload_identity <- function(engine, name, input_sha, trace) {
  files <- c("suite/run.R", "suite/memory.R", "dense/native.R", "dense/recipes.R",
    if (engine == "ledgr") "suite/ledgr.R" else "suite/r_peers/pmwr.R", "docker/Dockerfile", "docker/install.R")
  c(list(engine = engine,
    version = if (engine == "ledgr") ledgr$commit else unname(utils::installed.packages()["PMwR", "Version"]),
    image_declared = image, base_image = environment$base_image, lock_sha256 = environment$lock_sha256,
    input_sha256 = input_sha, workload = name, launch = paste(launch_options(name, trace), collapse = " "),
    settings = paste0(names(settings), "=", settings, collapse = ";"),
    cpu_model = machine$model, cpu_flags_sha256 = machine$flags_sha256),
    lapply(stats::setNames(files, files), function(file) sha256_text(file.path(home, file))))
}
payload_key <- function(identity) {
  temp <- tempfile()
  on.exit(unlink(temp))
  writeLines(paste0(names(identity), "=", unlist(identity)), temp)
  sha256(temp)
}
# A stored payload is used only if its files still hash as recorded.
payload_intact <- function(stored) {
  meta <- jsonlite::fromJSON(file.path(stored, "payload.json"), simplifyVector = FALSE)
  for (file in names(meta$files)) if (!identical(sha256(file.path(stored, file)), meta$files[[file]]))
    stop("the stored payload is damaged: ", file.path(stored, file))
  meta
}
# Stored under a temporary name first, so a stopped copy is never reused.
payload_store <- function(stored, from, files, meta) {
  partial <- paste0(stored, ".partial-", Sys.getpid())
  dir.create(partial, recursive = TRUE)
  stopifnot(file.copy(file.path(from, files), partial))
  meta$files <- lapply(stats::setNames(files, files), function(file) sha256(file.path(from, file)))
  write_json(meta, file.path(partial, "payload.json"))
  stopifnot(file.rename(partial, stored))
  meta
}
# One engine process. The launch time is taken here, immediately before it starts.
worker_call <- function(engine, name, input, out, trace) c("--vanilla", shQuote(file.path(home, "suite", "run.R")),
  paste0("--engine=", engine), paste0("--input=", shQuote(input)), paste0("--out=", shQuote(out)),
  paste0("--library=", shQuote(if (engine == "ledgr") ledgr$library else site)), launch_options(name, trace),
  paste0("--launch=", sprintf("%.6f", as.numeric(Sys.time()))))
now_utc <- function() format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")

if (command == "inputs") {
  # Made once per input by the unchanged October recipe; never regenerated.
  target <- input_path(workload$input)
  if (file.exists(target)) stop("input exists and is never overwritten: ", target)
  status <- system2(rscript, c("--vanilla", shQuote(file.path(home, "suite", "geometry.R")),
    shQuote(ledgr$library), workload$input, if (workload$lane == "scaling") "scaling" else "plain", shQuote(target)))
  stopifnot(status == 0L, file.exists(target))
  cat(sha256(target), "  ", basename(target), "\n", sep = "",
    file = file.path(home, "inputs", "SHA256SUMS"), append = TRUE)
  write_json(list(file = basename(target), sha256 = sha256(target), rows = length(readLines(target)) - 1L,
    recipe = "suite/geometry.R", recipe_sha256 = sha256_text(file.path(home, "suite", "geometry.R")),
    transform = if (workload$lane == "scaling") "scaling" else "none",
    producer = ledgr[c("requested", "commit", "source", "public", "version")],
    environment = environment, cpu = cpu()[c("model", "flags_sha256")],
    created_utc = format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC"),
    note = "A new file made by the October recipe. The October files and their byte hashes were not kept."),
    file.path(home, "inputs", paste0(workload$input, ".producer.json")))
  cat("wrote", target, "\n")
  quit(status = 0L)
}

if (command == "measure") {
  # Timed runs under suite/plan_pmwr_slice.md. Each engine is timed alone, in
  # its own block of fresh processes. A release run stores its timings for
  # reuse and will not time again what was attempted before. A development run
  # stores nothing, reuses nothing and keeps its record outside this repository.
  kind <- arg("run", "development")
  if (!kind %in% c("release", "development")) stop("--run is release or development")
  engines <- strsplit(arg("engines", "pmwr,ledgr"), ",", fixed = TRUE)[[1L]]
  if (!length(engines) || !all(engines %in% c("pmwr", "ledgr"))) stop("--engines takes pmwr, ledgr or both")
  engines <- intersect(c("pmwr", "ledgr"), engines)
  chosen <- chosen[order(match(chosen, names(workloads)))]
  # The plan's limits. Others are for testing this command and never a release.
  repetitions <- 5L
  attempt_limit <- as.numeric(arg("attempt-limit-sec", "1200"))
  budget <- as.numeric(arg("window-budget-sec", "10800"))
  spent_before <- as.numeric(arg("window-spent-sec", "0"))
  planned <- attempt_limit == 1200 && budget == 10800
  correction <- arg("correction")
  declared <- list(container_engine = arg("container-engine", NA_character_),
    host_power_plan = arg("power-plan", NA_character_), host_storage = arg("storage", NA_character_))
  id <- arg("id", paste0(format(Sys.time(), "%Y%m%d", tz = "UTC"), "-pmwr-measure"))
  records_root <- normalizePath(arg("records", file.path(home, "records")), winslash = "/", mustWork = FALSE)
  record <- file.path(records_root, id)
  if (file.exists(record)) stop("record exists and is never overwritten: ", record)
  if (kind == "development" && startsWith(paste0(records_root, "/"), paste0(home, "/")))
    stop("a development run keeps its record outside this repository: give --records=<folder>")
  if (kind == "release") {
    if (!planned) stop("a release run uses the plan's limits")
    if ("12x90" %in% chosen) stop("12x90 is a qualification workload; the plan does not time it")
    if (length(engines) != 2L) stop("a release run times both engines")
    if (!ledgr$public) stop("a release run needs a public ledgr commit")
    if (anyNA(c(image, unlist(declared)))) stop("a release run needs --image, --container-engine, --power-plan and --storage")
  }
  # What a timing depends on beyond the engine's own identity.
  status_field <- function(key) sub("^[^:]*:\\s*", "",
    grep(paste0("^", key, ":"), readLines("/proc/self/status"), value = TRUE)[1L])
  limit_of <- function(files) {
    hit <- files[file.exists(files)]
    if (length(hit)) paste(readLines(hit[1L], warn = FALSE), collapse = " ") else "no limit file"
  }
  # The filesystem the engines write their work to.
  mount_of <- function(path) {
    mounts <- strsplit(readLines("/proc/mounts"), " ", fixed = TRUE)
    point <- vapply(mounts, function(m) m[2L], "")
    under <- startsWith(paste0(normalizePath(path), "/"), paste0(sub("/$", "", point), "/"))
    hit <- which(under)[which.max(nchar(point[under]))]
    paste(mounts[[hit]][3L], "on", point[hit])
  }
  host <- c(list(logical_cpus = machine$logical_cpus, cpus_allowed = status_field("Cpus_allowed_list"),
    memory_kb = machine$memory_kb, kernel = machine$kernel,
    cpu_limit = limit_of(c("/sys/fs/cgroup/cpu.max", "/sys/fs/cgroup/cpu/cpu.cfs_quota_us")),
    memory_limit = limit_of(c("/sys/fs/cgroup/memory.max", "/sys/fs/cgroup/memory/memory.limit_in_bytes")),
    work_filesystem = mount_of(tempdir())), declared)
  # Stored timings were admitted by these checks; if the checks change, the
  # timings are not reused.
  contract <- c("suite/collect.R", "suite/records.R")
  contract <- lapply(stats::setNames(contract, contract), function(file) sha256_text(file.path(home, file)))
  timing_identity <- function(engine, name, input_sha) c(payload_identity(engine, name, input_sha, "false"),
    host, list(repetitions = repetitions), contract)
  clock <- function() proc.time()[["elapsed"]]
  attempts <- cells <- timings <- memory <- lifecycle <- plan <- list()
  checkpoint <- function() write_json(unname(attempts), file.path(record, "attempts.json"))
  dir.create(record, recursive = TRUE)
  failure <- NULL
  opened <- clock()
  tryCatch({
    # Before anything is timed: every input, every stored qualification and
    # the memory reading on this host. A problem here costs no timing.
    for (name in chosen) {
      input <- input_file(workloads[[name]]$input, environment, cache)
      folder <- file.path(record, name)
      dir.create(folder)
      qualified <- list()
      for (engine in c("ledgr", "pmwr")) {
        key <- payload_key(payload_identity(engine, name, input$sha256, "true"))
        stored <- file.path(payloads, paste0(engine, "-", key))
        if (!file.exists(file.path(stored, "payload.json"))) stop("no stored qualification of ", engine, " on ", name,
          " for this version, image, input and engine files: run qualify first")
        meta <- payload_intact(stored)
        qualified[[engine]] <- list(key = key, folder = stored, computed_for = meta$computed_for, computed_utc = meta$created_utc)
      }
      status <- system2(rscript, c("--vanilla", shQuote(file.path(home, "suite", "qualify.R")),
        paste0("--shape=", name), paste0("--input=", shQuote(input$path)),
        paste0("--ledgr=", shQuote(qualified$ledgr$folder)), paste0("--pmwr=", shQuote(qualified$pmwr$folder)),
        paste0("--out=", shQuote(folder))), stdout = file.path(folder, "qualify.stdout.txt"),
        stderr = file.path(folder, "qualify.stderr.txt"))
      if (status != 0L) stop("the stored qualification of ", name, " does not pass its checks")
      controls <- utils::read.csv(file.path(folder, "controls.csv"))
      plan[[name]] <- list(input = input, folder = folder,
        controls = stats::setNames(controls$control, controls$engine),
        decision_controls = stats::setNames(controls$decisions_control, controls$engine),
        label = utils::read.csv(file.path(folder, "comparison.csv"))[c("shape", "agreement", "reason", "ratio_admissible")],
        qualified = lapply(qualified, function(q) q[c("key", "computed_for", "computed_utc")]))
    }
    status <- system2(rscript, c("--vanilla", shQuote(file.path(home, "suite", "memory_check.R")),
      paste0("--out=", shQuote(record))), stdout = file.path(record, "memory_check.stdout.txt"),
      stderr = file.path(record, "memory_check.stderr.txt"))
    if (status != 0L) stop("the memory reading does not pass its checks on this host")
    opened <- clock()
    remaining <- function() budget - spent_before - (clock() - opened)
    for (name in chosen) for (engine in engines) {
      p <- plan[[name]]
      identity <- timing_identity(engine, name, p$input$sha256)
      key <- payload_key(identity)
      stored <- file.path(payloads, paste0("timing-", engine, "-", key))
      ledger <- paste0(stored, ".attempted.json")
      cell <- list(workload = name, engine = engine, key = key, identity = identity)
      clocks <- phases <- life <- NULL
      block <- "complete"
      if (kind == "release" && file.exists(file.path(stored, "payload.json"))) {
        meta <- payload_intact(stored)
        clocks <- utils::read.csv(file.path(stored, "timings.csv"))
        phases <- utils::read.csv(file.path(stored, "memory.csv"))
        life <- utils::read.csv(file.path(stored, "lifecycle.csv"))
        if (!identical(meta$control, p$controls[[engine]]) || nrow(clocks) != 2L * repetitions ||
          !setequal(clocks$repetition, seq_len(repetitions)) || !all(life$control == meta$control))
          stop("the stored timings of ", engine, " on ", name, " do not fit the current qualification")
        cell <- c(cell, list(source = "reused", timed_for = meta$computed_for, timed_utc = meta$created_utc, files = meta$files))
      } else if (kind == "release" && file.exists(ledger) && is.null(correction)) {
        earlier <- jsonlite::fromJSON(ledger, simplifyVector = FALSE)
        cell$source <- paste0("refused: already attempted for record ", earlier$record, " (", earlier$status,
          "); timing it again needs --correction=<reason>")
      } else {
        # Written before the first process starts, so a stopped block is known later.
        if (kind == "release") write_json(list(record = id, status = "started", utc = now_utc(), correction = correction), ledger)
        root <- tempfile(paste0("measure_", name, "_", engine, "_"))
        dir.create(root)
        stopped <- NULL
        done <- integer()
        for (repetition in seq_len(repetitions)) {
          a <- list(id = sprintf("%s_%s_%02d", name, engine, repetition), engine = engine, workload = name,
            repetition = repetition, mode = "measure")
          if (is.null(stopped) && remaining() <= 0) stopped <- "the window budget ran out"
          if (!is.null(stopped)) {
            attempts[[a$id]] <- c(a, list(status = paste("unrun:", stopped)))
            checkpoint()
            next
          }
          out <- file.path(root, sprintf("rep_%02d", repetition))
          a$started_utc <- now_utc()
          a$loadavg_before <- readLines("/proc/loadavg")
          attempts[[a$id]] <- c(a, list(status = "started"))
          checkpoint()
          # An attempt gets its limit or what is left of the window, whichever is less.
          allowed <- min(attempt_limit, remaining())
          call <- worker_call(engine, name, p$input$path, out, "false")
          began <- clock()
          status <- suppressWarnings(system2(rscript, call, stdout = file.path(p$folder, paste0(a$id, ".stdout.txt")),
            stderr = file.path(p$folder, paste0(a$id, ".stderr.txt")), timeout = ceiling(allowed)))
          a$wall_sec <- round(clock() - began, 3)
          a$loadavg_after <- readLines("/proc/loadavg")
          a$exit_code <- status
          a$last_phase <- if (file.exists(file.path(out, "phase.txt"))) readLines(file.path(out, "phase.txt")) else "not started"
          a$status <- if (status == 0L && identical(a$last_phase, "complete")) "complete" else
            if (status == 124L) paste("censored at the", if (allowed < attempt_limit) "window budget" else "attempt limit") else "failed"
          # Whatever the outcome, the process's own clocks, phases, memory and books are kept.
          kept <- file.path(p$folder, a$id)
          dir.create(kept)
          raw <- intersect(c("timing.json", "memory.csv", "phase.txt", "cold_books.csv", "warm_books.csv", "environment.txt"),
            list.files(out))
          stopifnot(file.copy(file.path(out, raw), kept))
          # No retry: a censored or failed attempt ends this engine's block.
          if (a$status == "complete") done <- c(done, repetition) else
            stopped <- paste("an earlier attempt was", sub(" at.*$", "", a$status))
          attempts[[a$id]] <- a
          checkpoint()
        }
        if (!is.null(stopped)) block <- paste("incomplete:", stopped)
        if (length(done)) {
          status <- system2(rscript, c("--vanilla", shQuote(file.path(home, "suite", "collect.R")),
            paste0("--root=", shQuote(root)), paste0("--engine=", engine), paste0("--workload=", name),
            paste0("--control=", p$controls[[engine]]), paste0("--runs=", workloads[[name]]$iterations),
            paste0("--completed=", paste(done, collapse = ",")), paste0("--input=", shQuote(p$input$path))),
            stdout = file.path(p$folder, paste0(engine, ".collect.stdout.txt")),
            stderr = file.path(p$folder, paste0(engine, ".collect.stderr.txt")))
          if (status == 0L) {
            clocks <- utils::read.csv(file.path(root, "timings.csv"))
            phases <- utils::read.csv(file.path(root, "memory.csv"))
            life <- utils::read.csv(file.path(root, "lifecycle.csv"))
          } else block <- paste0("invalid: a completed process did not pass collection; see ", name, "/",
            engine, ".collect.stderr.txt")
        }
        cell <- c(cell, list(source = if (block == "complete") "timed in this window" else block,
          timed_for = id, timed_utc = now_utc()))
        if (block == "complete" && kind == "release") cell$files <- payload_store(stored, root,
          c("timings.csv", "memory.csv", "lifecycle.csv"), list(schema = 1L, key = key, identity = identity,
            computed_for = id, created_utc = cell$timed_utc, control = p$controls[[engine]]))$files
        if (kind == "release") write_json(list(record = id, status = block, utc = now_utc(), correction = correction), ledger)
        unlink(root, recursive = TRUE)
      }
      if (!is.null(clocks)) {
        # Clocks of an incomplete block are kept and never summarised.
        kept_as <- if (block == "complete") "complete" else "incomplete"
        timings[[length(timings) + 1L]] <- cbind(clocks, block = kept_as, timed_utc = cell$timed_utc, timed_for = cell$timed_for)
        memory[[length(memory) + 1L]] <- cbind(phases, block = kept_as, timed_for = cell$timed_for)
        lifecycle[[length(lifecycle) + 1L]] <- cbind(life, block = kept_as, timed_for = cell$timed_for)
      }
      cells[[length(cells) + 1L]] <- cell
      cat(name, engine, cell$source, "\n")
    }
  }, error = function(e) failure <<- conditionMessage(e))
  # From here on the record is written whatever happened above.
  checkpoint()
  complete <- is.null(failure) && length(cells) == length(chosen) * length(engines) &&
    all(vapply(cells, function(cell) cell$source %in% c("reused", "timed in this window"), logical(1L)))
  labels <- do.call(rbind, lapply(plan, function(p) p$label))
  if (length(timings)) {
    timings <- do.call(rbind, timings)
    memory <- do.call(rbind, memory)
    utils::write.csv(timings, file.path(record, "timings.csv"), row.names = FALSE)
    utils::write.csv(memory, file.path(record, "memory.csv"), row.names = FALSE)
    utils::write.csv(do.call(rbind, lifecycle), file.path(record, "lifecycle.csv"), row.names = FALSE)
    whole <- timings[timings$block == "complete", ]
    if (nrow(whole)) {
      spread <- function(x) c(median = stats::median(x), min = min(x), max = max(x), runs = length(x))
      summary <- do.call(data.frame, stats::aggregate(clock_sec ~ arm + engine + workload, whole, spread))
      names(summary) <- sub("^clock_sec[.]", "clock_sec_", names(summary))
      at <- match(summary$workload, labels$shape)
      summary$agreement <- labels$agreement[at]
      # A ratio is shown only for a pair with the same trades and balances.
      peer <- summary$clock_sec_median[match(paste(summary$workload, summary$arm, "pmwr"),
        paste(summary$workload, summary$arm, summary$engine))]
      summary$ledgr_over_pmwr <- ifelse(labels$ratio_admissible[at] & summary$engine == "ledgr",
        summary$clock_sec_median / peer, NA_real_)
      utils::write.csv(summary, file.path(record, "summary.csv"), row.names = FALSE)
      # The plan's four memory figures; every phase of every run stays in memory.csv.
      named <- memory[memory$block == "complete" & memory$phase %in% c("preparation", "cold", "retained", "warm"), ]
      utils::write.csv(stats::aggregate(cbind(rss_kb, peak_kb) ~ phase + engine + workload, named, stats::median),
        file.path(record, "memory_summary.csv"), row.names = FALSE)
    }
  }
  packages <- utils::installed.packages(lib.loc = c(ledgr$library, .libPaths()))[, c("Package", "Version", "LibPath")]
  utils::write.csv(packages, file.path(record, "packages.csv"), row.names = FALSE)
  writeLines(machine$flags, file.path(record, "cpu_flags.txt"))
  write_json(list(schema = 1L, id = id, created_utc = now_utc(), mode = "measure", run = kind,
    status = if (!is.null(failure)) "failed" else if (complete) "complete" else "incomplete",
    failure = failure, correction = correction, reference = FALSE,
    not_reference_because = c(
      if (kind != "release") "a development run, not a release run",
      if (!planned) "run with limits other than the plan's",
      "the harness was read from a mounted folder; its commit is declared, not verified",
      "the image is not published; its identifier is declared by the launcher",
      "the container engine, host power plan and host storage are declared by the launcher",
      if (!ledgr$public) "the ledgr commit is not in the public repository"),
    harness = harness(),
    plan = list(path = "suite/plan_pmwr_slice.md", sha256 = sha256_text(file.path(home, "suite", "plan_pmwr_slice.md"))),
    ledgr = ledgr[c("requested", "commit", "source", "public", "version", "archive_sha256_observed")],
    peers = list(PMwR = unname(utils::installed.packages()["PMwR", "Version"])),
    environment = c(environment, list(image = image, image_is = "declared by the launcher")),
    host = host, settings = as.list(settings), engines = engines,
    cpu = machine[c("model", "flags_sha256", "logical_cpus", "memory_kb", "kernel")],
    limits = list(repetitions = repetitions, attempt_limit_sec = attempt_limit, window_budget_sec = budget,
      window_spent_before_sec = spent_before, window_used_sec = round(clock() - opened)),
    order = "workloads in the plan's order; within each, PMwR's block of processes, then ledgr's",
    workloads = lapply(names(plan), function(name) c(list(name = name,
      runs_per_arm = workloads[[name]]$iterations, input = paste0("inputs/", workloads[[name]]$input, ".csv"),
      input_sha256 = plan[[name]]$input$sha256, input_source = plan[[name]]$input$source),
      as.list(plan[[name]]$label[c("agreement", "reason", "ratio_admissible")]),
      list(controls = as.list(plan[[name]]$controls), decision_controls = as.list(plan[[name]]$decision_controls),
        qualification = plan[[name]]$qualified))),
    timings = cells,
    command = paste("Rscript bench.R", paste(commandArgs(TRUE), collapse = " "))), file.path(record, "manifest.json"))
  cat("record:", record, "\n")
  if (!is.null(failure)) cat("stopped:", failure, "\n")
  quit(status = if (complete) 0L else 1L)
}

# qualify: run each engine's native workflow with tracing, check its
# lifecycle, label the pair. Nothing here is a timing.
input <- input_file(workload$input, environment, cache)
input_sha <- input$sha256
id <- arg("id", paste0(format(Sys.time(), "%Y%m%d", tz = "UTC"), "-pmwr-", workload_name, "-qualify"))
record <- file.path(arg("records", file.path(home, "records")), id)
if (file.exists(record)) stop("record exists and is never overwritten: ", record)
dir.create(record, recursive = TRUE)
work <- tempfile("qualify_")
dir.create(work)
attempts <- list()
payload <- list()
for (engine in c("pmwr", "ledgr")) {
  out <- file.path(work, engine)
  identity <- payload_identity(engine, workload_name, input_sha, "true")
  key <- payload_key(identity)
  stored <- file.path(payloads, paste0(engine, "-", key))
  if (file.exists(file.path(stored, "payload.json"))) {
    meta <- payload_intact(stored)
    dir.create(out)
    stopifnot(file.copy(file.path(stored, payload_files), out))
    dir.create(file.path(record, engine))
    stopifnot(file.copy(file.path(stored, payload_files), file.path(record, engine)))
    attempts[[engine]] <- list(id = paste0(workload_name, "_", engine, "_qualify"), engine = engine,
      workload = workload_name, mode = "qualify", status = "reused", payload = key,
      computed_for = meta$computed_for, computed_utc = meta$created_utc)
    payload[[engine]] <- list(key = key, source = "reused", computed_for = meta$computed_for,
      computed_utc = meta$created_utc, identity = identity, files = meta$files)
    next
  }
  call <- worker_call(engine, workload_name, input$path, out, "true")
  started <- proc.time()[["elapsed"]]
  # Untimed, so the plan's timing limits do not apply: two hours, then failed.
  status <- system2(rscript, call, stdout = file.path(record, paste0(engine, ".stdout.txt")),
    stderr = file.path(record, paste0(engine, ".stderr.txt")), timeout = 7200)
  phase <- if (file.exists(file.path(out, "phase.txt"))) readLines(file.path(out, "phase.txt")) else "not started"
  attempts[[engine]] <- list(id = paste0(workload_name, "_", engine, "_qualify"), engine = engine,
    workload = workload_name, mode = "qualify", exit_code = status, last_phase = phase,
    status = if (status == 0L && identical(phase, "complete")) "complete" else "failed",
    wall_sec_untimed = round(proc.time()[["elapsed"]] - started), command = paste("Rscript", paste(call, collapse = " ")))
  if (attempts[[engine]]$status == "complete") {
    dir.create(file.path(record, engine))
    stopifnot(file.copy(file.path(out, payload_files), file.path(record, engine)))
    created <- now_utc()
    hashes <- payload_store(stored, out, payload_files, list(schema = 1L, key = key, identity = identity,
      computed_for = id, created_utc = created, wall_sec_untimed = attempts[[engine]]$wall_sec_untimed))$files
    attempts[[engine]]$payload <- key
    payload[[engine]] <- list(key = key, source = "computed for this record", computed_for = id,
      computed_utc = created, identity = identity, files = hashes)
  }
}
write_json(unname(attempts), file.path(record, "attempts.json"))
complete <- all(vapply(attempts, function(a) a$status %in% c("complete", "reused"), logical(1L)))
result <- list(agreement = NA_character_, reason = "an engine did not complete", ratio_admissible = FALSE)
if (complete) {
  status <- system2(rscript, c("--vanilla", shQuote(file.path(home, "suite", "qualify.R")),
    paste0("--shape=", workload_name), paste0("--input=", shQuote(input$path)),
    paste0("--ledgr=", shQuote(file.path(work, "ledgr"))), paste0("--pmwr=", shQuote(file.path(work, "pmwr"))),
    paste0("--out=", shQuote(record))), stdout = file.path(record, "qualify.stdout.txt"),
    stderr = file.path(record, "qualify.stderr.txt"))
  if (status == 0L) {
    comparison <- utils::read.csv(file.path(record, "comparison.csv"))
    result <- as.list(comparison[c("agreement", "reason", "ratio_admissible")])
    controls <- utils::read.csv(file.path(record, "controls.csv"))
    result$controls <- as.list(stats::setNames(controls$control, controls$engine))
    result$decision_controls <- as.list(stats::setNames(controls$decisions_control, controls$engine))
  } else {
    complete <- FALSE
    result$reason <- "a lifecycle check failed; see qualify.stderr.txt"
  }
}
packages <- utils::installed.packages(lib.loc = c(ledgr$library, .libPaths()))[, c("Package", "Version", "LibPath")]
utils::write.csv(packages, file.path(record, "packages.csv"), row.names = FALSE)
not_reference <- c(
  "the harness was read from a mounted folder; its commit is declared, not verified",
  "the image is not published; its identifier is declared by the launcher",
  if (!ledgr$public) "the ledgr commit is not in the public repository")
writeLines(machine$flags, file.path(record, "cpu_flags.txt"))
write_json(list(schema = 1L, id = id, created_utc = format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC"),
  mode = "qualify", status = if (complete) "complete" else "failed",
  reference = FALSE, not_reference_because = not_reference,
  harness = harness(),
  plan = list(path = "suite/plan_pmwr_slice.md", sha256 = sha256_text(file.path(home, "suite", "plan_pmwr_slice.md"))),
  ledgr = ledgr[c("requested", "commit", "source", "public", "version", "archive_sha256_observed")],
  peers = list(PMwR = unname(utils::installed.packages()["PMwR", "Version"])),
  payloads = payload,
  environment = c(environment, list(image = image, image_is = "declared by the launcher")),
  workload = list(name = workload_name, runs_per_arm = workload$iterations,
    input = paste0("inputs/", workload$input, ".csv"), input_sha256 = input_sha, input_source = input$source),
  settings = as.list(settings),
  cpu = machine[c("model", "flags_sha256", "logical_cpus", "memory_kb", "kernel")],
  command = paste("Rscript bench.R", paste(commandArgs(TRUE), collapse = " ")),
  result = result), file.path(record, "manifest.json"))
cat("record:", record, "\n")
cat("result:", if (complete) paste0(result$agreement, " (", result$reason, ")") else result$reason, "\n")
quit(status = if (complete) 0L else 1L)
