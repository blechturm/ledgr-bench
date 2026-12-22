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
  "500x1260" = list(input = "500x1260", lane = "dense", iterations = 1L),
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
  # Each Python peer has its own environment, built from its own lock file.
  # The image keeps the lock files it was built from.
  python <- sort(list.files(file.path(home, "docker", "python")))
  built <- "/opt/ledgr-bench/python-envs"
  if (!identical(python, sort(list.files(built))) || !all(vapply(python, function(file)
    identical(sha256_text(file.path(home, "docker", "python", file)), sha256_text(file.path(built, file))), logical(1L))))
    stop("the image's Python environments were not built from docker/python")
  # A container cannot name its own image, so the image is its recipe, its lock
  # files and the identifier its launcher declares.
  recipe <- c("docker/Dockerfile", "docker/install.R", "docker/packages.lock.csv", file.path("docker", "python", python))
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
# Math libraries run single-threaded for every engine. An engine's own
# parallelism (ledgr's DuckDB, a peer's data frames) is left at its default.
settings <- c(TZ = "UTC", OMP_NUM_THREADS = "1", OPENBLAS_NUM_THREADS = "1", MKL_NUM_THREADS = "1",
  NUMEXPR_NUM_THREADS = "1", NUMBA_NUM_THREADS = "1", PYTHONHASHSEED = "0", PYTHONDONTWRITEBYTECODE = "1")
harness_files <- function() {
  listed <- function(folder, pattern = NULL) file.path(folder, list.files(file.path(home, folder), pattern = pattern))
  sort(c("bench.R", "suite/run.R", "suite/ledgr.R", listed("suite/r_peers", "[.]R$"), listed("suite/python", "[.]py$"),
    "suite/qualify.R", "suite/records.R", "suite/geometry.R", "suite/memory.R", "suite/memory_check.R",
    "suite/collect.R", "suite/replay.R", "dense/native.R", "dense/recipes.R", "suite/plan.md",
    "docker/Dockerfile", "docker/install.R", "docker/packages.lock.csv", listed("docker/python")))
}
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

# The engines: ledgr and its peers. Every peer is compared with ledgr and with
# nothing else. A peer is admitted by adding it here, to the image and to the
# plan, and by a review.
peers <- list(
  pmwr = list(language = "R", package = "PMwR", adapter = "suite/r_peers/pmwr.R"),
  quantstrat = list(language = "R", package = "quantstrat", adapter = "suite/r_peers/quantstrat.R"),
  backtrader = list(language = "python", package = "backtrader", adapter = "suite/python/backtrader.py"),
  bt = list(language = "python", package = "bt", adapter = "suite/python/bt.py"),
  pybroker = list(language = "python", package = "lib-pybroker", adapter = "suite/python/pybroker.py"),
  vectorbt = list(language = "python", package = "vectorbt", adapter = "suite/python/vectorbt.py"),
  zipline = list(language = "python", package = "zipline-reloaded", adapter = "suite/python/zipline.py"),
  ml4t = list(language = "python", package = "ml4t-backtest", adapter = "suite/python/ml4t.py"),
  # An older ledgr release is a peer too: pinned by the commit of its tag and
  # built like the measured ledgr. Its adapter reuses parts of the current one.
  ledgr_v022 = list(language = "R", package = "ledgr", adapter = "suite/r_peers/ledgr_v022.R",
    commit = "7539be452ad15f5ee39e408d14c25f83aa58389b", shares = "suite/ledgr.R"),
  # The measured ledgr through its in-memory sweep, which keeps reduced
  # outputs. It is compared with the measured ledgr's durable run only.
  ledgr_sweep = list(language = "R", package = "ledgr", adapter = "suite/r_peers/ledgr_sweep.R",
    measured = TRUE, shares = "suite/ledgr.R", reduced = TRUE))

if (command == "reproduce") {
  # Replay a record from its manifest: the harness and ledgr are fetched by
  # the commits it names, never by a name or a current default.
  recorded <- normalizePath(arg("record"), winslash = "/")
  manifest <- jsonlite::fromJSON(file.path(recorded, "manifest.json"), simplifyVector = FALSE)
  stopifnot(identical(manifest$schema, 1L), identical(manifest$mode, "qualify"),
    identical(manifest$status, "complete"))
  # A record is replayed in the image it was made in: the same package lock and,
  # where the record names them, the same recipe files. The image itself can
  # only be declared; the replay says whether it was.
  if (!identical(manifest$environment$lock_sha256, environment$lock_sha256))
    stop("this image is not the environment the record was made in")
  for (file in intersect(c("docker/Dockerfile", "docker/install.R"), names(manifest$harness$files)))
    if (!identical(sha256_text(file.path(home, file)), manifest$harness$files[[file]]))
      stop("this image's recipe is not the record's: ", file)
  declared_image <- arg("image", NA_character_)
  # Exact names only: `$` would match a record's `peers` for `peer`.
  peer <- if (is.null(manifest[["peer"]])) "pmwr" else manifest[["peer"]]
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
    paste0("--payloads=", shQuote(tempfile("payloads_"))), paste0("--peer=", peer),
    if (!is.na(declared_image)) paste0("--image=", declared_image),
    paste0("--harness-commit=", commit), "--harness-dirty=false"))
  if (status != 0L) stop("the replayed run did not complete")
  # An R engine's outputs are one file per arm, a Python engine's one table per
  # file. Where the record has both engines' outputs they are compared in
  # full; the hashes alone are used only where it has not.
  kept <- function(engine) any(file.exists(file.path(recorded, engine, c("cold_native.rds", "cold_fills.csv"))))
  # A reduced-output engine is replayed by its hashes only.
  if (kept("ledgr") && kept(peer) && !isTRUE(peers[[peer]]$reduced)) {
    status <- system2(rscript, c("--vanilla", shQuote(file.path(comparator, "suite", "replay.R")),
      paste0("--recorded=", shQuote(recorded)), paste0("--replay=", shQuote(file.path(out, "replay"))),
      paste0("--engines=ledgr,", peer),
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
    environment = list(package_lock = "equal to the record's, checked against the packages installed in this image",
      image_recorded = manifest$environment$image, image_declared = declared_image,
      image_is = if (is.na(declared_image)) "not declared for this replay" else
        if (identical(declared_image, manifest$environment$image)) "declared, and the same as the record's" else
          "declared, and not the record's"),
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
now_utc <- function() format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")

lock <-utils::read.csv(file.path(home, "docker", "packages.lock.csv"), colClasses = "character")
# The library an engine's package is loaded from: the measured ledgr's, a
# pinned ledgr build's own, or the image's.
builds <- new.env()
engine_library <- function(engine) {
  if (engine == "ledgr" || isTRUE(peers[[engine]]$measured)) return(ledgr$library)
  commit <- peers[[engine]]$commit
  if (is.null(commit)) return(site)
  if (is.null(builds[[commit]])) builds[[commit]] <- setup_ledgr(environment, cache, requested = commit, archive = NULL)
  builds[[commit]]$library
}
engine_language <- function(engine) if (engine == "ledgr") "R" else peers[[engine]]$language
engine_adapter <- function(engine) if (engine == "ledgr") "suite/ledgr.R" else peers[[engine]]$adapter
python_lock <- function(peer) file.path("docker", "python", paste0(peer, ".lock"))
# A peer's package version, read from the lock file its environment was built from.
peer_version <- function(peer) {
  package <- peers[[peer]]$package
  if (package == "ledgr") return(as.character(utils::packageVersion(package, lib.loc = engine_library(peer))))
  if (peers[[peer]]$language == "R") return(lock$version[lock$package == package])
  line <- grep(paste0("^", package, "=="), readLines(file.path(home, python_lock(peer))), value = TRUE)
  sub(" .*$", "", sub("^[^=]*==", "", line))
}
# What identifies an engine's build: ledgr's commit; an R peer's version and
# the hash of the archive it was installed from; a Python peer's version and
# the hash of its whole locked environment.
engine_version <- function(engine) {
  if (engine == "ledgr") return(ledgr$commit)
  version <- peer_version(engine)
  stopifnot(length(version) == 1L)
  if (peers[[engine]]$package == "ledgr") return(paste(version,
    if (isTRUE(peers[[engine]]$measured)) ledgr$commit else peers[[engine]]$commit))
  paste(version, if (peers[[engine]]$language == "R") lock$sha256[lock$package == peers[[engine]]$package] else
    sha256_text(file.path(home, python_lock(engine))))
}
peer_versions <- function(names) lapply(stats::setNames(names, names), peer_version)

# One engine process: the program and its arguments. The launch time is taken
# here, immediately before it starts, and doubles as the token that ties the
# process's files to it.
launch_options <- function(name, trace) c("--workflow=durable",
  paste0("--iterations=", workloads[[name]]$iterations), paste0("--trace=", trace))
worker_call <- function(engine, name, input, out, trace) {
  common <- c(paste0("--engine=", engine), paste0("--input=", shQuote(input)), paste0("--out=", shQuote(out)),
    launch_options(name, trace))
  token <- paste0("--launch=", sprintf("%.6f", as.numeric(Sys.time())))
  if (engine_language(engine) == "R") list(program = rscript, args = c("--vanilla",
    shQuote(file.path(home, "suite", "run.R")), common,
    paste0("--library=", shQuote(engine_library(engine))), token)) else
    list(program = file.path("/opt/ledgr-bench/py", engine, "bin", "python"),
      args = c(shQuote(file.path(home, "suite", "python", "run.py")), common, token))
}
launch_token <- function(call) sub("^--launch=", "", call$args[length(call$args)])
command_line <- function(call) paste(basename(call$program), paste(call$args, collapse = " "))
# The launcher is part of what decides a process's work and its cold clock.
launcher <- local({
  temp <- tempfile()
  on.exit(unlink(temp))
  writeLines(c(deparse(worker_call), deparse(launch_options)), temp)
  sha256(temp)
})

# An engine's outputs are decided by what this lists and by nothing else. They
# are computed once per identity, stored under its hash, and reused after that.
payloads <- arg("payloads", file.path(cache, "payloads"))
# An R engine keeps one file per arm; a Python engine one table per file.
payload_required <- function(engine) c(if (engine_language(engine) == "R") c("cold_native.rds", "warm_native.rds") else
  paste0(rep(c("cold", "warm"), each = 4L), "_", c("fills", "equity", "holdings", "arm"), ".csv"),
  "cold_books.csv", "warm_books.csv", "environment.txt")
payload_listing <- function(engine, out) union(payload_required(engine),
  list.files(out, pattern = "^(cold|warm)_.*[.](csv|rds)$"))
# The image this runs in cannot name itself; its launcher declares it.
image <- arg("image", NA_character_)
payload_identity <- function(engine, name, input_sha, trace) {
  # The whole image is the environment: its key covers the recipe, every lock
  # file and the declared image. Beyond it, only the files that run this engine.
  files <- if (engine_language(engine) == "R") c("suite/run.R", "suite/memory.R", "dense/native.R",
    "dense/recipes.R", engine_adapter(engine), peers[[engine]]$shares) else
    c("suite/python/run.py", engine_adapter(engine))
  c(list(engine = engine, version = engine_version(engine),
    image_key = environment$image_key, image_declared = image, base_image = environment$base_image,
    input_sha256 = input_sha, workload = name, launch = paste(launch_options(name, trace), collapse = " "),
    launcher = launcher, settings = paste0(names(settings), "=", settings, collapse = ";"),
    cpu_model = machine$model, cpu_flags_sha256 = machine$flags_sha256),
    lapply(stats::setNames(files, files), function(file) sha256_text(file.path(home, file))))
}
payload_key <- function(identity) {
  temp <- tempfile()
  on.exit(unlink(temp))
  writeLines(paste0(names(identity), "=", unlist(identity)), temp)
  sha256(temp)
}
# A stored payload is used only if it is the one asked for, lists every file it
# must have, and each of them still hashes as recorded.
payload_intact <- function(stored, key, required) {
  meta <- jsonlite::fromJSON(file.path(stored, "payload.json"), simplifyVector = FALSE)
  if (!identical(meta$key, key) || !all(required %in% names(meta$files)))
    stop("the stored payload is not a complete record of what was asked for: ", stored)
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
# Whatever a process wrote is kept, whatever its outcome. Its captures are
# large, so they are kept only when something went wrong with it.
worker_files <- c("timing.json", "memory.csv", "phase.txt", "cold_books.csv", "warm_books.csv", "environment.txt")
keep_evidence <- function(out, kept, captures = FALSE) {
  dir.create(kept, recursive = TRUE, showWarnings = FALSE)
  files <- intersect(c(worker_files, if (captures) list.files(out, pattern = "^(cold|warm)_.*[.](csv|rds)$")), list.files(out))
  # Only what was in fact copied is reported as kept.
  invisible(files[file.copy(file.path(out, files), kept)])
}
# When an error or an interrupt arrives while a process runs: what it wrote so
# far is copied into the record and its attempt is closed as stopped. `attempts`
# is the caller's list, changed in place.
stop_attempt <- function(active, failure) {
  kept <- try(keep_evidence(active$out, active$kept, captures = TRUE), silent = TRUE)
  attempts[[active$key]]$status <<- paste("stopped:", failure)
  attempts[[active$key]]$kept <<- if (inherits(kept, "try-error")) "nothing could be copied" else kept
}
# Compare one peer's stored or fresh outputs with ledgr's and label the pair.
label_pair <- function(name, peer, input, ledgr_dir, peer_dir, out) system2(rscript, c("--vanilla",
  shQuote(file.path(home, "suite", "qualify.R")), paste0("--shape=", name), paste0("--input=", shQuote(input)),
  paste0("--peer=", peer), paste0("--ledgr=", shQuote(ledgr_dir)), paste0("--peer-outputs=", shQuote(peer_dir)),
  paste0("--out=", shQuote(out))), stdout = file.path(out, "qualify.stdout.txt"),
  stderr = file.path(out, "qualify.stderr.txt"))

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
    created_utc = now_utc(),
    note = "A new file made by the October recipe. The October files and their byte hashes were not kept."),
    file.path(home, "inputs", paste0(workload$input, ".producer.json")))
  cat("wrote", target, "\n")
  quit(status = 0L)
}

if (command == "measure") {
  # Timed runs under suite/plan.md. Each engine is timed alone, in
  # its own block of fresh processes. A release run stores its timings for
  # reuse and will not time again what was attempted before. A development run
  # stores nothing, reuses nothing and keeps its record outside this repository.
  kind <- arg("run", "development")
  if (!kind %in% c("release", "development")) stop("--run is release or development")
  everyone <- c(names(peers), "ledgr")
  engines <- strsplit(arg("engines", paste(everyone, collapse = ",")), ",", fixed = TRUE)[[1L]]
  if (!length(engines) || !all(engines %in% everyone)) stop("--engines takes: ", paste(everyone, collapse = ", "))
  engines <- intersect(everyone, engines)
  timed_peers <- setdiff(engines, "ledgr")
  chosen <- chosen[order(match(chosen, names(workloads)))]
  # The plan's limits. Others are for testing this command and never a release.
  repetitions <- 5L
  attempt_limit <- as.numeric(arg("attempt-limit-sec", "1200"))
  budget <- as.numeric(arg("window-budget-sec", "10800"))
  spent_before <- as.numeric(arg("window-spent-sec", "0"))
  if (anyNA(c(attempt_limit, budget, spent_before)) || !all(is.finite(c(attempt_limit, budget, spent_before))) ||
    attempt_limit <= 0 || budget <= 0 || spent_before < 0 || spent_before > budget)
    stop("the limits are positive numbers, and the time already spent lies between 0 and the budget")
  planned <- attempt_limit == 1200 && budget == 10800
  correction <- arg("correction")
  release <- arg("release")
  declared <- list(container_engine = arg("container-engine", NA_character_),
    host_power_plan = arg("power-plan", NA_character_), host_storage = arg("storage", NA_character_))
  id <- arg("id", paste0(format(Sys.time(), "%Y%m%d", tz = "UTC"), "-measure"))
  records_root <- normalizePath(arg("records", file.path(home, "records")), winslash = "/", mustWork = FALSE)
  record <- file.path(records_root, id)
  if (file.exists(record)) stop("record exists and is never overwritten: ", record)
  if (kind == "development" && startsWith(paste0(records_root, "/"), paste0(home, "/")))
    stop("a development run keeps its record outside this repository: give --records=<folder>")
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
    cpu_period = limit_of(c("/sys/fs/cgroup/cpu.max", "/sys/fs/cgroup/cpu/cpu.cfs_period_us")),
    memory_limit = limit_of(c("/sys/fs/cgroup/memory.max", "/sys/fs/cgroup/memory/memory.limit_in_bytes")),
    work_filesystem = mount_of(tempdir())), declared)
  if (kind == "release") {
    if (!planned || spent_before != 0) stop("a release run uses the plan's limits in one window")
    if ("12x90" %in% chosen) stop("12x90 is a qualification workload; the plan does not time it")
    if (!setequal(engines, everyone)) stop("a release run times every engine")
    if (!ledgr$public) stop("a release run needs a public ledgr commit")
    if (is.null(release)) stop("a release run names the ledgr release it is for: --release=<tag>")
    if (!identical(github_commit(release), ledgr$commit))
      stop("release ", release, " is not the ledgr commit being measured")
    if (anyNA(c(image, unlist(declared)))) stop("a release run needs --image, --container-engine, --power-plan and --storage")
    if (any(unlist(host[c("cpu_limit", "cpu_period", "memory_limit")]) == "no limit file"))
      stop("a release run needs readable CPU and memory limits; this host shows none")
    # One release run per release. Another needs a stated correction.
    for (other in list.files(records_root, pattern = "^manifest[.]json$", recursive = TRUE, full.names = TRUE)) {
      seen <- tryCatch(jsonlite::fromJSON(other, simplifyVector = FALSE), error = function(e) list())
      if (identical(seen[["run"]], "release") && identical(seen[["release"]], release) && is.null(correction))
        stop("release ", release, " already has the record ", seen[["id"]], "; another run needs --correction=<reason>")
    }
  }
  # Stored timings were admitted by these checks; if the checks change, the
  # timings are not reused.
  contract <- c("suite/collect.R", "suite/records.R")
  contract <- lapply(stats::setNames(contract, contract), function(file) sha256_text(file.path(home, file)))
  timing_identity <- function(engine, name, input_sha) c(payload_identity(engine, name, input_sha, "false"),
    host, list(repetitions = repetitions, priming = "one untimed process before the timed ones"), contract)
  timing_files <- c("timings.csv", "memory.csv", "lifecycle.csv")
  clock <- function() proc.time()[["elapsed"]]
  attempts <- cells <- timings <- memory <- lifecycle <- plan <- list()
  failure <- NULL
  opened <- clock()
  checkpoint <- function() write_json(unname(attempts), file.path(record, "attempts.json"))
  # Written when the run starts and again whenever it ends, so a run that is
  # stopped from outside still leaves a readable record.
  write_manifest <- function(status) write_json(list(schema = 1L, id = id, created_utc = now_utc(), mode = "measure",
    run = kind, release = release, status = status, failure = failure, correction = correction, reference = FALSE,
    not_reference_because = c(
      if (kind != "release") "a development run, not a release run",
      if (!planned) "run with limits other than the plan's",
      "the harness was read from a mounted folder; its commit is declared, not verified",
      "the image is not published; its identifier is declared by the launcher",
      "the container engine, host power plan and host storage are declared by the launcher",
      if (!ledgr$public) "the ledgr commit is not in the public repository"),
    harness = harness(),
    plan = list(path = "suite/plan.md", sha256 = sha256_text(file.path(home, "suite", "plan.md"))),
    ledgr = ledgr[c("requested", "commit", "source", "public", "version", "archive_sha256_observed")],
    peers = peer_versions(names(peers)),
    environment = c(environment, list(image = image, image_is = "declared by the launcher")),
    host = host, settings = as.list(settings), engines = engines,
    cpu = machine[c("model", "flags_sha256", "logical_cpus", "memory_kb", "kernel")],
    limits = list(repetitions = repetitions, attempt_limit_sec = attempt_limit, window_budget_sec = budget,
      window_spent_before_sec = spent_before, window_used_sec = round(clock() - opened)),
    order = "workloads in the plan's order; within each, every peer's block of processes, then ledgr's",
    workloads = lapply(names(plan), function(name) list(name = name,
      runs_per_arm = workloads[[name]]$iterations, input = paste0("inputs/", workloads[[name]]$input, ".csv"),
      input_sha256 = plan[[name]]$input$sha256, input_source = plan[[name]]$input$source,
      pairs = plan[[name]]$pairs, ledgr_qualification = plan[[name]]$ledgr[c("key", "computed_for", "computed_utc")])),
    timings = cells,
    command = paste("Rscript bench.R", paste(commandArgs(TRUE), collapse = " "))), file.path(record, "manifest.json"))
  dir.create(record, recursive = TRUE)
  write_manifest("started")
  # The process running when an error or an interrupt arrives: what it wrote so
  # far is copied into the record before anything else.
  # And the block whose completed processes are being collected and stored:
  # their captures are still in a temporary folder until that is done.
  active <- collecting <- NULL
  stopped_by <- function(e) {
    failure <<- if (inherits(e, "interrupt")) "interrupted" else conditionMessage(e)
    if (!is.null(active)) try(stop_attempt(active, failure), silent = TRUE)
    if (!is.null(collecting)) try({
      for (repetition in collecting$done) keep_evidence(file.path(collecting$root, sprintf("rep_%02d", repetition)),
        file.path(collecting$folder, sprintf("%s_%s_%02d", collecting$name, collecting$engine, repetition)), captures = TRUE)
      cells[[length(cells) + 1L]] <<- list(workload = collecting$name, engine = collecting$engine,
        source = paste("stopped while its processes were collected:", failure))
    }, silent = TRUE)
  }
  tryCatch({
    # Before anything is timed: every input, every stored qualification, every
    # stored timing that would be reused, and the memory reading on this host.
    # A problem here costs no timing.
    # A qualification that was run and failed is known and is carried into the
    # record as such. One that was never run, or is damaged, stops the run.
    qualified <- function(engine, name, input) {
      key <- payload_key(payload_identity(engine, name, input$sha256, "true"))
      stored <- file.path(payloads, paste0(engine, "-", key))
      if (!file.exists(file.path(stored, "payload.json"))) {
        failed <- paste0(stored, ".failed.json")
        if (engine != "ledgr" && file.exists(failed)) return(c(list(key = key, failed = TRUE),
          jsonlite::fromJSON(failed, simplifyVector = FALSE)[c("record", "status")]))
        stop("no stored qualification of ", engine, " on ", name,
          " for this version, image, input and engine files: run qualify first")
      }
      meta <- payload_intact(stored, key, payload_required(engine))
      list(key = key, failed = FALSE, folder = stored, computed_for = meta$computed_for, computed_utc = meta$created_utc)
    }
    for (name in chosen) {
      input <- input_file(workloads[[name]]$input, environment, cache)
      folder <- file.path(record, name)
      dir.create(folder)
      reference <- qualified("ledgr", name, input)
      pairs <- controls <- list()
      # The peers being timed; ledgr timed alone still rests on one qualified pair.
      for (peer in if (length(timed_peers)) timed_peers else names(peers)[1L]) {
        theirs <- qualified(peer, name, input)
        if (theirs$failed) {
          pairs[[peer]] <- list(agreement = NA_character_, ratio_admissible = FALSE, not_timed = TRUE,
            reason = paste0("its qualification did not complete; see record ", theirs$record))
          next
        }
        out <- file.path(folder, paste0("qualification-", peer))
        dir.create(out)
        if (label_pair(name, peer, input$path, reference$folder, theirs$folder, out) != 0L)
          stop("the stored qualification of ", peer, " on ", name, " does not pass its checks")
        hashes <- utils::read.csv(file.path(out, "controls.csv"))
        controls[["ledgr"]] <- hashes$control[hashes$engine == "ledgr"]
        controls[[peer]] <- hashes$control[hashes$engine == peer]
        pairs[[peer]] <- c(as.list(utils::read.csv(file.path(out, "comparison.csv"))[c("agreement", "reason", "ratio_admissible")]),
          list(control = controls[[peer]], decision_control = hashes$decisions_control[hashes$engine == peer],
            ledgr_control = controls[["ledgr"]], ledgr_decision_control = hashes$decisions_control[hashes$engine == "ledgr"],
            qualification = theirs[c("key", "computed_for", "computed_utc")]))
      }
      if (is.null(controls[["ledgr"]])) stop("no peer has a completed qualification on ", name)
      blocks <- list()
      for (engine in engines) {
        identity <- timing_identity(engine, name, input$sha256)
        key <- payload_key(identity)
        stored <- file.path(payloads, paste0("timing-", engine, "-", key))
        block <- list(identity = identity, key = key, stored = stored, reuse = NULL)
        if (kind == "release" && file.exists(file.path(stored, "payload.json"))) {
          meta <- payload_intact(stored, key, timing_files)
          clocks <- utils::read.csv(file.path(stored, "timings.csv"))
          life <- utils::read.csv(file.path(stored, "lifecycle.csv"))
          phases <- utils::read.csv(file.path(stored, "memory.csv"))
          # The priming process is repetition 0, the timed ones 1 to five.
          every <- sort(paste(rep(0:repetitions, each = 2L), c("cold", "warm")))
          if (!identical(meta$control, controls[[engine]]) || !identical(sort(paste(clocks$repetition, clocks$arm)), every) ||
            !identical(sort(paste(life$repetition, life$arm)), every) || !all(life$control == meta$control) ||
            !all(clocks$workload == name) || !all(clocks$engine == engine) ||
            !all(clocks$runs == workloads[[name]]$iterations) || !setequal(phases$repetition, 0:repetitions))
            stop("the stored timings of ", engine, " on ", name, " do not fit the current qualification and plan")
          block$reuse <- list(meta = meta, clocks = clocks, phases = phases, life = life)
        }
        blocks[[engine]] <- block
      }
      plan[[name]] <- list(input = input, folder = folder, ledgr = reference, pairs = pairs, controls = controls, blocks = blocks)
    }
    status <- system2(rscript, c("--vanilla", shQuote(file.path(home, "suite", "memory_check.R")),
      paste0("--out=", shQuote(record))), stdout = file.path(record, "memory_check.stdout.txt"),
      stderr = file.path(record, "memory_check.stderr.txt"))
    if (status != 0L) stop("the memory reading does not pass its checks on this host")
    write_manifest("timing")
    opened <- clock()
    remaining <- function() budget - spent_before - (clock() - opened)
    for (name in chosen) for (engine in engines) {
      p <- plan[[name]]
      b <- p$blocks[[engine]]
      ledger <- paste0(b$stored, ".attempted.json")
      cell <- list(workload = name, engine = engine, key = b$key, identity = b$identity)
      clocks <- phases <- life <- NULL
      block <- "complete"
      if (isTRUE(p$pairs[[engine]]$not_timed)) {
        cell$source <- paste("not timed:", p$pairs[[engine]]$reason)
      } else if (!is.null(b$reuse)) {
        clocks <- b$reuse$clocks
        phases <- b$reuse$phases
        life <- b$reuse$life
        cell <- c(cell, list(source = "reused", timed_for = b$reuse$meta$computed_for,
          timed_utc = b$reuse$meta$created_utc, files = b$reuse$meta$files))
      } else if (kind == "release" && file.exists(ledger) && is.null(correction)) {
        earlier <- jsonlite::fromJSON(ledger, simplifyVector = FALSE)
        cell$source <- paste0("refused: already attempted for record ", earlier$record, " (", earlier$status,
          "); timing it again needs --correction=<reason>")
      } else {
        root <- tempfile(paste0("measure_", name, "_", engine, "_"))
        dir.create(root)
        stopped <- NULL
        done <- integer()
        tokens <- character()
        started <- FALSE
        # Repetition 0 is the priming process: the same work, run first and not
        # timed with the others, so that whatever an engine compiles and keeps
        # on first use is in place for all five timed processes. Its clocks
        # are kept and reported apart.
        for (repetition in 0:repetitions) {
          a <- list(id = sprintf("%s_%s_%02d", name, engine, repetition), engine = engine, workload = name,
            repetition = repetition, kind = if (repetition == 0L) "priming" else "timed", mode = "measure")
          if (is.null(stopped) && remaining() < 1) stopped <- "the window budget ran out"
          if (!is.null(stopped)) {
            attempts[[a$id]] <- c(a, list(status = paste("unrun:", stopped)))
            checkpoint()
            next
          }
          # A block counts as attempted from its first launch, not before.
          if (kind == "release" && !started) write_json(list(record = id, status = "started", utc = now_utc(),
            correction = correction), ledger)
          started <- TRUE
          out <- file.path(root, sprintf("rep_%02d", repetition))
          # An attempt gets its limit or what is left of the window, whichever is less.
          allowed <- min(attempt_limit, remaining())
          a$started_utc <- now_utc()
          a$loadavg_before <- readLines("/proc/loadavg")
          attempts[[a$id]] <- c(a, list(status = "started"))
          checkpoint()
          active <- list(out = out, kept = file.path(p$folder, a$id), key = a$id)
          # The launch time is the start of the cold clock, so nothing is done
          # between taking it and starting the process: the attempt was written
          # above, and its token and command are added after it ends.
          call <- worker_call(engine, name, p$input$path, out, "false")
          began <- clock()
          status <- suppressWarnings(system2(call$program, call$args, stdout = file.path(p$folder, paste0(a$id, ".stdout.txt")),
            stderr = file.path(p$folder, paste0(a$id, ".stderr.txt")), timeout = max(1, floor(allowed))))
          a$wall_sec <- round(clock() - began, 3)
          a$launch <- launch_token(call)
          a$command <- command_line(call)
          a$loadavg_after <- readLines("/proc/loadavg")
          a$exit_code <- status
          a$last_phase <- if (file.exists(file.path(out, "phase.txt"))) readLines(file.path(out, "phase.txt")) else "not started"
          a$status <- if (status == 0L && identical(a$last_phase, "complete")) "complete" else
            if (status == 124L) paste("censored at the", if (allowed < attempt_limit) "window budget" else "attempt limit") else "failed"
          a$kept <- keep_evidence(out, file.path(p$folder, a$id), captures = a$status != "complete")
          active <- NULL
          # No retry: a censored or failed attempt ends this engine's block.
          if (a$status == "complete") {
            done <- c(done, repetition)
            tokens <- c(tokens, a$launch)
          } else stopped <- paste("an earlier attempt was", sub(" at.*$", "", a$status))
          attempts[[a$id]] <- a
          checkpoint()
        }
        if (!is.null(stopped)) block <- paste("incomplete:", stopped)
        collecting <- list(root = root, done = done, folder = p$folder, name = name, engine = engine)
        if (length(done)) {
          status <- system2(rscript, c("--vanilla", shQuote(file.path(home, "suite", "collect.R")),
            paste0("--root=", shQuote(root)), paste0("--engine=", engine), paste0("--workload=", name),
            paste0("--control=", p$controls[[engine]]), paste0("--runs=", workloads[[name]]$iterations),
            paste0("--completed=", paste(done, collapse = ",")), paste0("--launches=", paste(tokens, collapse = ",")),
            paste0("--input=", shQuote(p$input$path))),
            stdout = file.path(p$folder, paste0(engine, ".collect.stdout.txt")),
            stderr = file.path(p$folder, paste0(engine, ".collect.stderr.txt")))
          if (status == 0L) {
            clocks <- utils::read.csv(file.path(root, "timings.csv"))
            phases <- utils::read.csv(file.path(root, "memory.csv"))
            life <- utils::read.csv(file.path(root, "lifecycle.csv"))
          } else {
            block <- paste0("invalid: a completed process did not pass collection; see ", name, "/",
              engine, ".collect.stderr.txt")
            # What failed the check is kept with the attempt it belongs to.
            for (repetition in done) keep_evidence(file.path(root, sprintf("rep_%02d", repetition)),
              file.path(p$folder, sprintf("%s_%s_%02d", name, engine, repetition)), captures = TRUE)
          }
        }
        cell <- c(cell, list(source = if (block == "complete") "timed in this window" else block,
          timed_for = id, timed_utc = now_utc()))
        if (block == "complete" && kind == "release") cell$files <- payload_store(b$stored, root, timing_files,
          list(schema = 1L, key = b$key, identity = b$identity, computed_for = id, created_utc = cell$timed_utc,
            control = p$controls[[engine]]))$files
        if (kind == "release" && started) write_json(list(record = id, status = block, utc = now_utc(),
          correction = correction), ledger)
        collecting <- NULL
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
    # The tables and the summary.
    if (length(timings)) {
      timings <- do.call(rbind, timings)
      memory <- do.call(rbind, memory)
      utils::write.csv(timings, file.path(record, "timings.csv"), row.names = FALSE)
      utils::write.csv(memory, file.path(record, "memory.csv"), row.names = FALSE)
      utils::write.csv(do.call(rbind, lifecycle), file.path(record, "lifecycle.csv"), row.names = FALSE)
      # The priming processes, kept apart. What an engine had already compiled
      # and cached before its priming process ran is not known here.
      utils::write.csv(timings[timings$repetition == 0L, ], file.path(record, "priming.csv"), row.names = FALSE)
      whole <- timings[timings$block == "complete" & timings$repetition > 0L, ]
      if (nrow(whole)) {
        spread <- function(x) c(median = stats::median(x), min = min(x), max = max(x), runs = length(x))
        summary <- do.call(data.frame, stats::aggregate(clock_sec ~ arm + engine + workload, whole, spread))
        names(summary) <- sub("^clock_sec[.]", "clock_sec_", names(summary))
        # A peer's row says how it agrees with ledgr. A ratio is shown only for
        # a pair with the same trades and balances.
        pair <- function(row, what) {
          found <- plan[[summary$workload[row]]]$pairs[[summary$engine[row]]]
          if (is.null(found)) NA else found[[what]]
        }
        summary$agreement_with_ledgr <- vapply(seq_len(nrow(summary)), function(row) as.character(pair(row, "agreement")), "")
        admitted <- vapply(seq_len(nrow(summary)), function(row) isTRUE(as.logical(pair(row, "ratio_admissible"))), logical(1L))
        ours <- summary$clock_sec_median[match(paste(summary$workload, summary$arm, "ledgr"),
          paste(summary$workload, summary$arm, summary$engine))]
        summary$ledgr_over_peer <- ifelse(admitted, ours / summary$clock_sec_median, NA_real_)
        utils::write.csv(summary, file.path(record, "summary.csv"), row.names = FALSE)
        # The plan's four memory figures; every phase of every run stays in memory.csv.
        named <- memory[memory$block == "complete" & memory$repetition > 0L &
          memory$phase %in% c("preparation", "cold", "retained", "warm"), ]
        utils::write.csv(stats::aggregate(cbind(rss_kb, peak_kb) ~ phase + engine + workload, named, stats::median),
          file.path(record, "memory_summary.csv"), row.names = FALSE)
      }
    }
    packages <- utils::installed.packages(lib.loc = c(ledgr$library, .libPaths()))[, c("Package", "Version", "LibPath")]
    utils::write.csv(packages, file.path(record, "packages.csv"), row.names = FALSE)
    writeLines(machine$flags, file.path(record, "cpu_flags.txt"))
  }, error = stopped_by, interrupt = stopped_by)
  # From here on the record is written whatever happened above.
  checkpoint()
  complete <- is.null(failure) && length(cells) == length(chosen) * length(engines) &&
    all(vapply(cells, function(cell) cell$source %in% c("reused", "timed in this window") ||
      startsWith(cell$source, "not timed:"), logical(1L)))
  write_manifest(if (!is.null(failure)) "failed" else if (complete) "complete" else "incomplete")
  cat("record:", record, "\n")
  if (!is.null(failure)) cat("stopped:", failure, "\n")
  quit(status = if (complete) 0L else 1L)
}

# qualify: run one peer's and ledgr's native workflows with tracing, check each
# engine's lifecycle, label the pair. Nothing here is a timing.
peer <- arg("peer", names(peers)[1L])
if (!peer %in% names(peers)) stop("--peer takes: ", paste(names(peers), collapse = ", "))
input <- input_file(workload$input, environment, cache)
input_sha <- input$sha256
id <- arg("id", paste0(format(Sys.time(), "%Y%m%d", tz = "UTC"), "-", peer, "-", workload_name, "-qualify"))
record <- file.path(arg("records", file.path(home, "records")), id)
if (file.exists(record)) stop("record exists and is never overwritten: ", record)
dir.create(record, recursive = TRUE)
work <- tempfile("qualify_")
dir.create(work)
attempts <- list()
payload <- list()
result <- list(agreement = NA_character_, reason = "an engine did not complete", ratio_admissible = FALSE)
failure <- NULL
checkpoint <- function() write_json(unname(attempts), file.path(record, "attempts.json"))
# Written when the run starts and again whenever it ends, so a run that is
# stopped from outside still leaves a readable record.
write_manifest <- function(status) write_json(list(schema = 1L, id = id, created_utc = now_utc(),
  mode = "qualify", status = status, failure = failure,
  reference = FALSE, not_reference_because = c(
    "the harness was read from a mounted folder; its commit is declared, not verified",
    "the image is not published; its identifier is declared by the launcher",
    if (!ledgr$public) "the ledgr commit is not in the public repository"),
  harness = harness(),
  plan = list(path = "suite/plan.md", sha256 = sha256_text(file.path(home, "suite", "plan.md"))),
  ledgr = ledgr[c("requested", "commit", "source", "public", "version", "archive_sha256_observed")],
  peer = peer, peers = peer_versions(peer),
  payloads = payload,
  environment = c(environment, list(image = image, image_is = "declared by the launcher")),
  workload = list(name = workload_name, runs_per_arm = workload$iterations,
    input = paste0("inputs/", workload$input, ".csv"), input_sha256 = input_sha, input_source = input$source),
  settings = as.list(settings),
  cpu = machine[c("model", "flags_sha256", "logical_cpus", "memory_kb", "kernel")],
  command = paste("Rscript bench.R", paste(commandArgs(TRUE), collapse = " ")),
  result = result), file.path(record, "manifest.json"))
write_manifest("started")
# The process running when an error or an interrupt arrives: what it wrote so
# far is copied into the record.
active <- NULL
stopped_by <- function(e) {
  failure <<- if (inherits(e, "interrupt")) "interrupted" else conditionMessage(e)
  if (!is.null(active)) try(stop_attempt(active, failure), silent = TRUE)
}
complete <- FALSE
tryCatch({
  for (engine in c(peer, "ledgr")) {
    out <- file.path(work, engine)
    identity <- payload_identity(engine, workload_name, input_sha, "true")
    key <- payload_key(identity)
    stored <- file.path(payloads, paste0(engine, "-", key))
    attempt <- list(id = paste0(workload_name, "_", engine, "_qualify"), engine = engine,
      workload = workload_name, mode = "qualify", payload = key)
    if (file.exists(file.path(stored, "payload.json"))) {
      meta <- payload_intact(stored, key, payload_required(engine))
      dir.create(out)
      stopifnot(file.copy(file.path(stored, names(meta$files)), out))
      dir.create(file.path(record, engine))
      stopifnot(file.copy(file.path(stored, names(meta$files)), file.path(record, engine)))
      attempts[[engine]] <- c(attempt, list(status = "reused",
        computed_for = meta$computed_for, computed_utc = meta$created_utc))
      payload[[engine]] <- list(key = key, source = "reused", computed_for = meta$computed_for,
        computed_utc = meta$created_utc, identity = identity, files = meta$files)
    } else {
      attempts[[engine]] <- c(attempt, list(status = "started", started_utc = now_utc()))
      checkpoint()
      active <- list(out = out, kept = file.path(record, engine), key = engine)
      call <- worker_call(engine, workload_name, input$path, out, "true")
      started <- proc.time()[["elapsed"]]
      # Untimed, so the plan's timing limits do not apply: two hours, then failed.
      status <- system2(call$program, call$args, stdout = file.path(record, paste0(engine, ".stdout.txt")),
        stderr = file.path(record, paste0(engine, ".stderr.txt")), timeout = 7200)
      phase <- if (file.exists(file.path(out, "phase.txt"))) readLines(file.path(out, "phase.txt")) else "not started"
      attempt <- c(attempt, list(exit_code = status, last_phase = phase,
        status = if (status == 0L && identical(phase, "complete")) "complete" else "failed",
        wall_sec_untimed = round(proc.time()[["elapsed"]] - started), command = command_line(call)))
      if (attempt$status == "complete") {
        dir.create(file.path(record, engine))
        kept <- payload_listing(engine, out)
        stopifnot(file.copy(file.path(out, kept), file.path(record, engine)))
        created <- now_utc()
        hashes <- payload_store(stored, out, kept, list(schema = 1L, key = key, identity = identity,
          computed_for = id, created_utc = created, wall_sec_untimed = attempt$wall_sec_untimed))$files
        payload[[engine]] <- list(key = key, source = "computed for this record", computed_for = id,
          computed_utc = created, identity = identity, files = hashes)
        # An earlier attempt that did not complete is no longer the last word.
        unlink(paste0(stored, ".failed.json"))
      } else {
        attempt$kept <- keep_evidence(out, file.path(record, engine), captures = TRUE)
        # A qualification that ran and failed is known: a timing run carries
        # the engine as not timed on this workload instead of stopping.
        dir.create(payloads, recursive = TRUE, showWarnings = FALSE)
        write_json(list(record = id, status = "failed", exit_code = status, last_phase = phase, utc = now_utc()),
          paste0(stored, ".failed.json"))
      }
      active <- NULL
      attempts[[engine]] <- attempt
    }
    # Written after every engine, so the first is on record if the second stops the run.
    checkpoint()
  }
  complete <- all(vapply(attempts, function(a) a$status %in% c("complete", "reused"), logical(1L)))
  if (complete) {
    if (label_pair(workload_name, peer, input$path, file.path(work, "ledgr"), file.path(work, peer), record) == 0L) {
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
  writeLines(machine$flags, file.path(record, "cpu_flags.txt"))
}, error = stopped_by, interrupt = stopped_by)
complete <- complete && is.null(failure)
checkpoint()
write_manifest(if (complete) "complete" else "failed")
cat("record:", record, "\n")
cat("result:", if (complete) paste0(result$agreement, " (", result$reason, ")") else
  if (is.null(failure)) result$reason else failure, "\n")
quit(status = if (complete) 0L else 1L)
