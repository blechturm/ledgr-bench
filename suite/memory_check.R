# Qualify the memory reading before any timed record: it must see a known
# allocation, separate two phases, see a child process, and each of these
# checks must be able to fail. Never times.
file <- sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE)[1L])
here <- dirname(normalizePath(file, winslash = "/"))
source(file.path(here, "memory.R"))
out <- sub("^--out=", "", grep("^--out=", commandArgs(TRUE), value = TRUE)[1L])
dir.create(out, recursive = TRUE, showWarnings = FALSE)
rows <- list()
note <- function(check, observed, required, passed) {
  rows[[length(rows) + 1L]] <<- data.frame(check = check, observed = observed, required = required, passed = passed)
}
mb <- function(kb) round(kb / 1024)
size_mb <- 400
memory_reset()
before <- memory_read()
x <- rep(1, size_mb * 1024 * 1024 / 8)
during <- memory_read()
close_to <- function(kb) kb >= 390 * 1024 && kb <= 420 * 1024
note("a 400 MB vector raises resident memory by its size", mb(during$rss_kb - before$rss_kb), "390 to 420 MB",
  close_to(during$rss_kb - before$rss_kb))
note("the peak covers the vector", mb(during$peak_kb - before$rss_kb), "390 to 420 MB",
  close_to(during$peak_kb - before$rss_kb))
rm(x)
invisible(gc())
released <- memory_read()
note("releasing it lowers resident memory", mb(during$rss_kb - released$rss_kb), ">= 300 MB",
  during$rss_kb - released$rss_kb >= 300 * 1024)
# Without a reset the peak still shows the earlier phase: this is the reading
# that would be wrong, and the check below it shows the reset removes it.
note("without a reset the old peak remains", mb(released$peak_kb - released$rss_kb), ">= 300 MB",
  released$peak_kb - released$rss_kb >= 300 * 1024)
memory_reset()
fresh <- memory_read()
note("after a reset the peak starts at resident memory", mb(fresh$peak_kb - fresh$rss_kb), "<= 8 MB",
  fresh$peak_kb - fresh$rss_kb <= 8 * 1024)
note("no child process is seen when there is none", fresh$children, "0", fresh$children == 0L)
child <- pipe("sleep 3", "r")
Sys.sleep(0.5)
with_child <- memory_read()
note("a child process is seen", with_child$children, ">= 1", with_child$children >= 1L)
close(child)
after_child <- memory_read()
note("the child is gone after it exits", after_child$children, "0", after_child$children == 0L)
rows <- do.call(rbind, rows)
write.csv(rows, file.path(out, "memory_check.csv"), row.names = FALSE)
print(rows, row.names = FALSE)
if (!all(rows$passed)) stop("the memory reading failed its checks")
cat("MEMORY READING QUALIFIED\n")
