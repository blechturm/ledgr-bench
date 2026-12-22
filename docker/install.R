# Install the bench packages from the image's dated snapshot, except those
# named in `later`, and check every downloaded archive against the lock file.
# A mismatch stops the build.
home <- "/opt/ledgr-bench"
wanted <- c(
  "PMwR", "TTR",                                                   # peer and its indicator
  "collapse", "codetools", "DBI", "digest", "duckdb", "rlang",     # ledgr imports
  "tibble", "yyjsonr", "cpp11",
  "jsonlite")                                                      # harness
# A package named here comes from a later snapshot than the image's; every
# other package, its dependencies included, stays on the image's snapshot.
# PMwR 1.3-1 (CRAN, 2026-11-19) fixes the journal prices of 1.3-0.
later <- c(PMwR = "https://p3m.dev/cran/__linux__/noble/2026-11-24")
options(timeout = 600)
available <- utils::available.packages()
for (package in names(later)) available[package, ] <- utils::available.packages(repos = later[[package]])[package, ]
closure <- unique(c(wanted, unlist(tools::package_dependencies(wanted, db = available,
  which = c("Depends", "Imports", "LinkingTo"), recursive = TRUE))))
base <- rownames(utils::installed.packages(priority = "base"))
closure <- sort(setdiff(closure, base))
contrib <- file.path(home, "repo", "src", "contrib")
dir.create(contrib, recursive = TRUE)
got <- utils::download.packages(closure, contrib, available = available, quiet = TRUE)
stopifnot(setequal(got[, 1L], closure))
observed <- data.frame(package = got[, 1L],
  version = unname(available[got[, 1L], "Version"]),
  file = basename(got[, 2L]),
  sha256 = unname(tools::sha256sum(got[, 2L])),
  snapshot = ifelse(got[, 1L] %in% names(later), later[got[, 1L]], getOption("repos")[["CRAN"]]))
observed <- observed[order(observed$package), ]
utils::write.csv(observed, file.path(home, "packages.observed.csv"), row.names = FALSE)
lock <- utils::read.csv(file.path(home, "packages.lock.csv"), colClasses = "character")
if (nrow(lock)) {
  same <- identical(lock$package, observed$package) && identical(lock$version, observed$version) &&
    identical(lock$sha256, observed$sha256)
  if (!same) {
    print(merge(lock, observed, by = "package", all = TRUE, suffixes = c(".lock", ".observed")))
    stop("downloaded packages do not match packages.lock.csv")
  }
} else {
  message("EMPTY LOCK: writing packages.observed.csv only; bench.R refuses an empty lock.")
}
tools::write_PACKAGES(contrib, type = "source")
utils::install.packages(closure, repos = paste0("file://", file.path(home, "repo")), type = "source")
installed <- utils::installed.packages()
stopifnot(all(closure %in% rownames(installed)),
  identical(unname(installed[observed$package, "Version"]), observed$version))
unlink(file.path(home, "repo"), recursive = TRUE)
