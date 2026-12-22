entered <- as.numeric(Sys.time())
entered_elapsed <- proc.time()[["elapsed"]]
file <- sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value=TRUE)[1L])
here <- dirname(normalizePath(file,winslash="/"))
source(file.path(here,"../dense/native.R"))
source(file.path(here,"memory.R"))
out <- dense_arg("out")
if(dir.exists(out)) stop("worker output must be new")
dir.create(out,recursive=TRUE)
# Entering a phase closes the one before it: its resident memory at its end and
# its peak, then a new peak starts.
current_phase <- "startup"
cat("phase,rss_kb,peak_kb,children\n",file=file.path(out,"memory.csv"))
phase <- function(name) {
  m <- memory_read()
  cat(sprintf("%s,%.0f,%.0f,%d\n",current_phase,m$rss_kb,m$peak_kb,m$children),file=file.path(out,"memory.csv"),append=TRUE)
  memory_reset()
  current_phase <<- name
  writeLines(name,file.path(out,"phase.txt"))
}
phase("import")
engine <- dense_arg("engine")
# A ledgr build, whatever its version, is loaded and checked as ledgr is.
kind <- if(startsWith(engine,"ledgr")) "ledgr" else engine
.libPaths(c(dense_arg("library"),if(kind=="ledgr") .libPaths() else .Library),include.site=kind=="ledgr")
workflow <- dense_arg("workflow","durable")
iterations <- as.integer(dense_arg("iterations","1"))
stopifnot(length(iterations)==1L,!is.na(iterations),iterations>=1L)
package <- switch(kind,ledgr="ledgr",pmwr="PMwR",quantstrat="quantstrat")
suppressPackageStartupMessages(library(package,character.only=TRUE))
source(file.path(here,if(engine=="ledgr") "ledgr.R" else paste0("r_peers/",engine,".R")))
# An adapter that keeps reduced outputs says which; no durable run stands
# behind them, so there is no run record to read and nothing to recover.
kept <- if(exists("suite_kept")) suite_kept else c("fills","equity","holdings")
durable <- kind=="ledgr" && !exists("suite_kept")
if(!durable && kind=="ledgr") workflow <- "sweep"
invisible(compiler::enableJIT(3L))
imported <- proc.time()[["elapsed"]]
phase("input")
input <- if(kind=="ledgr") dense_arg("input") else read.csv(dense_arg("input"))
if(kind!="ledgr") input$ts_utc <- as.POSIXct(input$ts_utc,format="%Y-%m-%dT%H:%M:%SZ",tz="UTC")
input_end <- proc.time()[["elapsed"]]
phase("preparation")
prepared <- suite_prepare(input,out)
prep_end <- proc.time()[["elapsed"]]
timing <- list()
seen <- character()
for (arm in c("cold","warm")) {
  if(arm=="warm") {
    invisible(gc())
    phase("retained")
    Sys.sleep(0.6)
  }
  phase(arm)
  # Between start and finish: the engine's runs with their outputs in memory,
  # and nothing else. No check, no file, no lifecycle read.
  labels <- paste0(if(arm=="warm" && identical(dense_arg("gut"),"completed")) "suite_cold" else paste0("suite_",arm),
    if(iterations>1L) sprintf("_%04d",seq_len(iterations)) else "")
  start <- proc.time()[["elapsed"]]
  results <- vector("list",iterations)
  for(iteration in seq_len(iterations)) {
    # Decisions and averages are read once per process: the cold arm's last run.
    traced <- identical(dense_arg("trace"),"true") && arm=="cold" && iteration==iterations
    results[[iteration]] <- if(kind=="ledgr") suite_run(prepared,trace=traced,workflow=workflow,run_id=labels[iteration]) else
      suite_run(prepared,trace=traced)
  }
  finish <- proc.time()[["elapsed"]]
  phase("record")
  # Outside the clocks. First the clock and the last run's capture are written,
  # so that a check stopping the process below cannot lose them. The launch
  # token ties this file to the one process the launcher started.
  timing[[arm]] <- list(arm=arm,launch=dense_arg("launch"),workflow=workflow,requested=iterations,completed=iterations,
    clock_sec=if(arm=="cold") entered-as.numeric(dense_arg("launch"))+finish-entered_elapsed else finish-start,
    startup_sec=if(arm=="cold") entered-as.numeric(dense_arg("launch")) else NULL,
    import_sec=if(arm=="cold") imported-entered_elapsed else NULL,
    input_sec=if(arm=="cold" && kind!="ledgr") input_end-imported else NULL,
    preparation_sec=if(arm=="cold") prep_end-input_end else NULL,
    iteration_sec=finish-start,pid=Sys.getpid(),
    outputs=if(exists("suite_kept")) paste(kept,collapse=";") else "fills;equity;cash;asset_holdings")
  jsonlite::write_json(unname(timing),file.path(out,"timing.json"),auto_unbox=TRUE,digits=NA,pretty=TRUE)
  result <- results[[iterations]]
  result$arm <- arm
  saveRDS(result,file.path(out,paste0(arm,"_native.rds")),compress=FALSE,version=3L)
  rm(result)
  # Then every run's lifecycle evidence, the checks and the books.
  economic <- lapply(results,function(x) x[kept])
  books <- data.frame(iteration=seq_len(iterations),run_id=labels,
    financial_identical=vapply(economic,identical,logical(1L),economic[[1L]]))
  if(durable) {
    info <- do.call(rbind,lapply(results,function(x) suite_identity(prepared,x$run_id)))
    books$run_id <- info$run_id
    books$status <- info$status
    books$pulse_count <- as.numeric(info$pulse_count)
    books$snapshot_hash <- info$snapshot_hash
    books$config_hash <- info$config_hash
    books$ledgr_version <- info$ledgr_version
    write.csv(books,file.path(out,paste0(arm,"_books.csv")),row.names=FALSE)
    stopifnot(all(books$pulse_count==vapply(results,function(x) nrow(x$equity),0L)))
    # A run that ledgr answered from an already completed run did no work.
    if(any(books$run_id %in% seen) || anyDuplicated(books$run_id)) stop("Completed-run reuse detected")
    seen <- c(seen,books$run_id)
  }
  write.csv(books,file.path(out,paste0(arm,"_books.csv")),row.names=FALSE)
  stopifnot(nrow(books)==iterations,all(books$financial_identical))
  rm(results,economic)
}
phase("validation")
# The engine that ran is the one installed in the library this run was given.
stopifnot(identical(normalizePath(dirname(getNamespaceInfo(package,"path"))),normalizePath(dense_arg("library"))))
if(durable && workflow=="durable") for(arm in c("cold","warm"))
  suite_validate_terminal(prepared,readRDS(file.path(out,paste0(arm,"_native.rds"))))
phase("complete")
writeLines(c(paste("JIT:",compiler::enableJIT(3L)),capture.output(sessionInfo())),
  file.path(out,"environment.txt"))
