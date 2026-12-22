"""One Python engine process: the counterpart of suite/run.R.

It loads one adapter, runs its cold and warm arms and writes clocks, memory
rows, run books and the last run's native outputs. It implements no fills,
funding or accounting; those are the engine's.
"""
import argparse
import gc
import importlib.metadata
import importlib.util
import json
import os
import sys
import time
from pathlib import Path

ENTERED = time.time()
ENTRY_MONOTONIC = time.perf_counter()
HERE = Path(__file__).resolve().parent
# The adapters are named after the packages they drive. Keep this folder off
# the import path so that `import bt` finds the package, not the adapter.
sys.path = [x for x in sys.path if Path(x or ".").resolve() != HERE]


def memory_read():
    """Resident memory now, its kernel high-water mark, and live child processes."""
    figures = {}
    with open("/proc/self/status", encoding="ascii") as status:
        for line in status:
            key, _, value = line.partition(":")
            if key in ("VmRSS", "VmHWM"):
                figures[key] = int(value.split()[0])
    me = str(os.getpid())
    children = 0
    for entry in os.listdir("/proc"):
        if entry.isdigit():
            try:
                with open(f"/proc/{entry}/stat", encoding="ascii", errors="replace") as stat:
                    children += stat.read().rpartition(") ")[2].split()[1] == me
            except OSError:
                pass
    return figures["VmRSS"], figures["VmHWM"], children


def memory_reset():
    """Start a new peak at the current resident memory; fails loudly if it cannot."""
    with open("/proc/self/clear_refs", "w", encoding="ascii") as handle:
        handle.write("5")


def main():
    parser = argparse.ArgumentParser()
    for key in ("engine", "input", "out", "launch"):
        parser.add_argument("--" + key, required=True)
    parser.add_argument("--trace", choices=["true", "false"], default="false")
    parser.add_argument("--iterations", type=int, default=1)
    parser.add_argument("--workflow", default="durable")
    args = parser.parse_args()
    if args.iterations < 1:
        parser.error("iterations must be positive")
    trace = args.trace == "true"
    out = Path(args.out)
    out.mkdir(parents=True, exist_ok=False)

    # Entering a phase closes the one before it: its resident memory at its end
    # and its peak, then a new peak starts.
    current = ["startup"]
    (out / "memory.csv").write_text("phase,rss_kb,peak_kb,children\n", encoding="ascii")

    def phase(name):
        rss, peak, children = memory_read()
        with open(out / "memory.csv", "a", encoding="ascii") as rows:
            rows.write(f"{current[0]},{rss},{peak},{children}\n")
        memory_reset()
        current[0] = name
        (out / "phase.txt").write_text(name + "\n", encoding="ascii")

    phase("import")
    import pandas as pd
    spec = importlib.util.spec_from_file_location("native_adapter", HERE / (args.engine + ".py"))
    adapter = importlib.util.module_from_spec(spec)
    sys.modules[spec.name] = adapter
    spec.loader.exec_module(adapter)
    imported = time.perf_counter()
    phase("input")
    bars = pd.read_csv(args.input, float_precision="round_trip")
    bars["ts_utc"] = pd.to_datetime(bars.ts_utc, utc=True)
    input_end = time.perf_counter()
    phase("preparation")
    prepared = adapter.prepare(bars, out)
    prep_end = time.perf_counter()
    times = []
    for arm in ("cold", "warm"):
        if arm == "warm":
            gc.collect()
            phase("retained")
            time.sleep(0.6)
        phase(arm)
        labels = [f"suite_{arm}" + (f"_{i:04d}" if args.iterations > 1 else "") for i in range(1, args.iterations + 1)]
        # Between start and finish: the engine's runs with their outputs in
        # memory, and nothing else. No check and no file.
        start = time.perf_counter()
        results = []
        for iteration in range(args.iterations):
            # Decisions and averages are read once per process: the cold arm's last run.
            results.append(adapter.run(prepared, trace=trace and arm == "cold" and iteration == args.iterations - 1))
        finish = time.perf_counter()
        phase("record")
        # Outside the clocks. First the clock and the last run's outputs, so a
        # check that stops the process below cannot lose them. The launch
        # token ties these files to the one process the launcher started.
        cold = arm == "cold"
        times.append(dict(arm=arm, launch=args.launch, workflow=args.workflow, requested=args.iterations,
            completed=args.iterations,
            clock_sec=ENTERED - float(args.launch) + finish - ENTRY_MONOTONIC if cold else finish - start,
            startup_sec=ENTERED - float(args.launch) if cold else None,
            import_sec=imported - ENTRY_MONOTONIC if cold else None,
            input_sec=input_end - imported if cold else None,
            preparation_sec=prep_end - input_end if cold else None,
            iteration_sec=finish - start, pid=os.getpid(), outputs="fills;equity;cash;asset_holdings"))
        (out / "timing.json").write_text(json.dumps(times, indent=2), encoding="ascii")
        for name, frame in results[-1].items():
            if frame is not None:
                frame.to_csv(out / f"{arm}_{name}.csv", index=False, float_format="%.17g")
        (out / f"{arm}_arm.csv").write_text(f"arm\n{arm}\n", encoding="ascii")
        # Then the books: every run of the arm must have given the same results.
        same = [all(result[name].equals(results[0][name]) for name in ("fills", "equity", "holdings"))
                for result in results]
        with open(out / f"{arm}_books.csv", "w", encoding="ascii") as book:
            book.write("iteration,run_id,financial_identical\n")
            for i, (label, identical) in enumerate(zip(labels, same), start=1):
                book.write(f"{i},{label},{'TRUE' if identical else 'FALSE'}\n")
        if not all(same):
            raise RuntimeError("the runs of one arm gave different results")
        # Nothing of this arm may still be held when the next one starts.
        del results, frame
        locals()  # backtrader inspects caller frames; refresh them after the deletion
    phase("validation")
    # The engine that ran is the one in the environment built for it: this
    # interpreter belongs to that environment, and what is installed there is
    # what its lock file lists, no more and no less.
    def canonical(name):
        return name.lower().replace("_", "-").replace(".", "-")
    lock = HERE.parent.parent / "docker" / "python" / (args.engine + ".lock")
    locked = set()
    for line in lock.read_text(encoding="utf-8").splitlines():
        if line[:1].isalnum() and "==" in line:
            name, _, version = line.split()[0].partition("==")
            locked.add(f"{canonical(name)}=={version}")
    installed = {f"{canonical(d.metadata['Name'])}=={d.version}" for d in importlib.metadata.distributions()}
    if Path(sys.prefix).resolve() != Path("/opt/ledgr-bench/py") / args.engine or installed != locked:
        raise RuntimeError("this is not the locked environment of " + args.engine + ": "
            + ", ".join(sorted(installed ^ locked)[:8]))
    packages = sorted(f"{d.metadata['Name']}=={d.version}" for d in importlib.metadata.distributions())
    threads = [f"{key}={os.environ.get(key)}" for key in ("OMP_NUM_THREADS", "OPENBLAS_NUM_THREADS",
        "MKL_NUM_THREADS", "NUMEXPR_NUM_THREADS", "NUMBA_NUM_THREADS", "PYTHONHASHSEED")]
    (out / "environment.txt").write_text("\n".join(["python " + sys.version.replace("\n", " "),
        "reuse: " + adapter.REUSE] + threads + packages) + "\n", encoding="utf-8")
    phase("complete")


if __name__ == "__main__":
    main()
