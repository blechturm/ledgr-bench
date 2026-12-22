# Linux resident memory of this process, read from the kernel.
# rss_kb is resident memory now. peak_kb is the kernel's own high-water mark
# since the last memory_reset(), so a phase's peak is exact, not a sample.
# children counts live child processes: an engine that starts one has memory
# this reading does not cover.
memory_read <- function() {
  if (!file.exists("/proc/self/status")) return(list(rss_kb = NA_real_, peak_kb = NA_real_, children = NA_integer_))
  status <- readLines("/proc/self/status")
  kb <- function(key) as.numeric(gsub("[^0-9]", "", grep(paste0("^", key, ":"), status, value = TRUE)))
  pid <- as.character(Sys.getpid())
  parents <- vapply(list.files("/proc", pattern = "^[0-9]+$"), function(p) {
    stat <- tryCatch(suppressWarnings(readLines(file.path("/proc", p, "stat"), n = 1L)), error = function(e) character())
    if (length(stat)) strsplit(sub("^.*\\) ", "", stat), " ", fixed = TRUE)[[1L]][2L] else NA_character_
  }, "")
  list(rss_kb = kb("VmRSS"), peak_kb = kb("VmHWM"), children = sum(parents == pid, na.rm = TRUE))
}
# Start a new peak at the current resident memory.
memory_reset <- function() if (file.exists("/proc/self/clear_refs")) writeLines("5", "/proc/self/clear_refs")
