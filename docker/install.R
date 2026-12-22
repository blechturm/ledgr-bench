# Install the R packages of the bench image and check every downloaded archive
# against the lock file. A mismatch stops the build.
#
# Packages come from the image's dated CRAN snapshot, with two kinds of
# exception, both named here and recorded per package in the lock file:
# a package taken from a later snapshot, and a package that exists only on
# GitHub and is taken as the archive of one commit.
home <- "/opt/ledgr-bench"
wanted <- c(
  "PMwR", "TTR",                                                   # peer and its indicator
  "collapse", "codetools", "DBI", "digest", "duckdb", "rlang",     # ledgr imports
  "tibble", "yyjsonr", "cpp11",
  "jsonlite")                                                      # harness
# PMwR 1.3-1 (CRAN, 2026-11-19) fixes the journal prices of 1.3-0. Its
# dependencies stay on the image's snapshot.
later <- c(PMwR = "https://p3m.dev/cran/__linux__/noble/2026-11-24")
# quantstrat and the two packages it needs are not on CRAN. Listed in the
# order they must be installed.
github <- c(
  FinancialInstrument = "braverock/FinancialInstrument/98bcf09fc80e25611897404dcd59321ef67850ac",
  blotter = "braverock/blotter/dddb448f7a5d6eb63dfbe421ba80779e820a3601",
  quantstrat = "braverock/quantstrat/1114e4a1a8a3b68d2fb7a62b52d743cbc5e4b39f")
options(timeout = 600)
base <- rownames(utils::installed.packages(priority = "base"))

# The GitHub archives first: their DESCRIPTION files say which CRAN packages
# they need.
archives <- file.path(home, "github")
dir.create(archives, recursive = TRUE)
pinned <- lapply(names(github), function(package) {
  parts <- strsplit(github[[package]], "/", fixed = TRUE)[[1L]]
  url <- paste0("https://codeload.github.com/", parts[1L], "/", parts[2L], "/tar.gz/", parts[3L])
  file <- file.path(archives, paste0(package, "_", substr(parts[3L], 1L, 12L), ".tar.gz"))
  utils::download.file(url, file, mode = "wb", quiet = TRUE)
  top <- sub("/.*$", "", utils::untar(file, list = TRUE)[1L])
  unpacked <- tempfile()
  utils::untar(file, files = file.path(top, "DESCRIPTION"), exdir = unpacked)
  description <- read.dcf(file.path(unpacked, top, "DESCRIPTION"))
  stopifnot(identical(unname(description[1L, "Package"]), package))
  needs <- unlist(lapply(intersect(c("Depends", "Imports", "LinkingTo"), colnames(description)), function(field)
    gsub("\\s*\\(.*?\\)|\\s", "", strsplit(description[1L, field], ",", fixed = TRUE)[[1L]], perl = TRUE)))
  list(package = package, version = unname(description[1L, "Version"]), file = file, url = url,
    needs = setdiff(needs, c("R", "", base, names(github))))
})
wanted <- unique(c(wanted, unlist(lapply(pinned, function(p) p$needs))))

available <- utils::available.packages()
for (package in names(later)) available[package, ] <- utils::available.packages(repos = later[[package]])[package, ]
closure <- unique(c(wanted, unlist(tools::package_dependencies(wanted, db = available,
  which = c("Depends", "Imports", "LinkingTo"), recursive = TRUE))))
closure <- sort(setdiff(closure, base))
contrib <- file.path(home, "repo", "src", "contrib")
dir.create(contrib, recursive = TRUE)
got <- utils::download.packages(closure, contrib, available = available, quiet = TRUE)
stopifnot(setequal(got[, 1L], closure))
observed <- rbind(
  data.frame(package = got[, 1L],
    version = unname(available[got[, 1L], "Version"]),
    file = basename(got[, 2L]),
    sha256 = unname(tools::sha256sum(got[, 2L])),
    snapshot = ifelse(got[, 1L] %in% names(later), later[got[, 1L]], getOption("repos")[["CRAN"]])),
  do.call(rbind, lapply(pinned, function(p) data.frame(package = p$package, version = p$version,
    file = basename(p$file), sha256 = unname(tools::sha256sum(p$file)), snapshot = p$url))))
# Sorted the same way in every locale, so the lock file reads the same everywhere.
observed <- observed[order(observed$package, method = "radix"), ]
rownames(observed) <- NULL
utils::write.csv(observed, file.path(home, "packages.observed.csv"), row.names = FALSE)
lock <- utils::read.csv(file.path(home, "packages.lock.csv"), colClasses = "character")
if (nrow(lock)) {
  same <- identical(lock$package, observed$package) && identical(lock$version, observed$version) &&
    identical(lock$sha256, observed$sha256) && identical(lock$snapshot, observed$snapshot)
  if (!same) {
    print(merge(lock, observed, by = "package", all = TRUE, suffixes = c(".lock", ".observed")))
    stop("downloaded packages do not match packages.lock.csv")
  }
} else {
  message("EMPTY LOCK: writing packages.observed.csv only; bench.R refuses an empty lock.")
}
tools::write_PACKAGES(contrib, type = "source")
utils::install.packages(closure, repos = paste0("file://", file.path(home, "repo")), type = "source")
for (p in pinned) utils::install.packages(p$file, repos = NULL, type = "source")
installed <- utils::installed.packages()
stopifnot(all(observed$package %in% rownames(installed)),
  identical(unname(installed[observed$package, "Version"]), observed$version))
unlink(file.path(home, c("repo", "github")), recursive = TRUE)
