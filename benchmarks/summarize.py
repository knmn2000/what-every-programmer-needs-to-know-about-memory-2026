#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Derive summary CSVs from raw benchmark CSVs and run the sanity checks.

    python3 summarize.py artifacts/host_b

Reads every <bench-id>.raw.csv in the directory and writes <bench-id>.summary.csv
beside it. The exit status is 0 when no check fails, 1 when a check fails, and 2
when a raw file breaks the schema.
"""

from __future__ import annotations

import argparse
import csv
import json
import math
import os
import re
import statistics
import sys
from collections import defaultdict
from pathlib import Path

RAW_COLUMNS = ["run_id", "bench", "host", "core_type", "variant", "param",
               "param_value", "metric", "unit", "run_index", "value"]
SUMMARY_COLUMNS = ["bench", "host", "core_type", "variant", "param", "param_value",
                   "metric", "unit", "n", "median", "q1", "q3"]
CONFIG_COLUMNS = SUMMARY_COLUMNS[:8]
UNITS = {
    "ns", "us", "GB/s", "GHz", "count",
    "Mops/s", "GFLOP/s", "ms", "Mmsg/s", "ns/msg", "Mlookups/s", "ns/lookup",
}

# Theoretical DRAM peak in GB/s at the vendor's rated memory speed:
# 192-bit LPDDR5-6400 on the M3 Pro, two 64-bit channels of DDR5-5600 on the
# i7-14700K. Override it when the DIMMs run at another speed.
DRAM_PEAK_GBS = {"host_a": 153.6, "host_b": 89.6}
DRAM_SIZE = 128 << 20    # past every cache on both hosts
IN_CACHE_PEAK_GBS = 400  # 64 bytes per cycle at 6 GHz
TOLERANCE = 0.15


class SchemaError(Exception):
    pass


class Stats:
    def __init__(self, values):
        self.n = len(values)
        self.median = statistics.median(values)
        # The inclusive method treats the runs as the whole sample, so the
        # quartiles never fall outside the measured range.
        self.q1, _, self.q3 = (statistics.quantiles(values, n=4, method="inclusive")
                               if self.n > 1 else values * 3)


def read_raw(path):
    """Return {config tuple: {run_index: value}} after checking every row."""
    bench = path.name[:-len(".raw.csv")]
    runs = defaultdict(dict)
    with path.open(newline="") as handle:
        reader = csv.reader(handle)
        header = next(reader, None)
        if header != RAW_COLUMNS:
            raise SchemaError(f"{path}: header is {header}, expected {RAW_COLUMNS}")
        for cells in reader:
            where = f"{path}:{reader.line_num}"
            if len(cells) != len(RAW_COLUMNS):
                raise SchemaError(f"{where}: {len(cells)} columns, expected {len(RAW_COLUMNS)}")
            row = dict(zip(RAW_COLUMNS, cells))
            if row["bench"] != bench:
                raise SchemaError(f"{where}: bench '{row['bench']}' in a file for '{bench}'")
            if row["unit"] not in UNITS:
                raise SchemaError(f"{where}: unknown unit '{row['unit']}'")
            if not re.fullmatch(r"\d+", row["param_value"]) or not re.fullmatch(r"\d+", row["run_index"]):
                raise SchemaError(f"{where}: param_value and run_index must be plain integers")
            try:
                value = float(row["value"])
            except ValueError:
                value = math.nan
            if not math.isfinite(value) or (value < 0 if row["unit"] == "count" else value <= 0):
                raise SchemaError(f"{where}: value '{row['value']}' is out of range for unit '{row['unit']}'")
            row["param_value"] = int(row["param_value"])
            config = tuple(row[column] for column in CONFIG_COLUMNS)
            run_index = int(row["run_index"])
            if run_index in runs[config]:
                raise SchemaError(f"{where}: run {run_index} appears twice for {config}")
            runs[config][run_index] = value
    if not runs:
        raise SchemaError(f"{path}: no data rows")
    return runs


def write_summary(path, summary):
    partial = path.with_name(path.name + ".partial")
    with partial.open("w", newline="") as handle:
        writer = csv.writer(handle, lineterminator="\n")
        writer.writerow(SUMMARY_COLUMNS)
        for config, stats in sorted(summary.items()):
            writer.writerow([*config, stats.n, f"{stats.median:.6f}",
                             f"{stats.q1:.6f}", f"{stats.q3:.6f}"])
    os.replace(partial, path)


class Checks:
    def __init__(self):
        self.failed = False

    def report(self, status, name, detail):
        self.failed |= status == "FAIL"
        print(f"{status:<4}  {name}: {detail}")

    def expect(self, name, problems, passed):
        if problems:
            shown = "; ".join(problems[:4])
            more = f"; and {len(problems) - 4} more" if len(problems) > 4 else ""
            self.report("FAIL", name, shown + more)
        else:
            self.report("PASS", name, passed)


def series(summary, core_type, metric, variant=None):
    """Return [(param_value, Stats)] in ascending order of the parameter."""
    points = [(config[5], stats) for config, stats in summary.items()
              if config[2] == core_type and config[6] == metric
              and variant in (None, config[3])]
    return sorted(points, key=lambda point: point[0])


def core_types(summary):
    return sorted({config[2] for config in summary})


def variants(summary, metric):
    return sorted({config[3] for config in summary if config[6] == metric})


def size_label(size):
    return f"{size >> 20} MiB" if size >= 1 << 20 else f"{size / 1024:g} KiB"


def check_run_counts(checks, summary, bench, min_runs):
    short = [f"{config[2]} {config[3]} {config[5]} has {stats.n}"
             for config, stats in sorted(summary.items()) if stats.n < min_runs]
    checks.expect(f"{bench} run count", short, f"at least {min_runs} runs per configuration")


def check_environment(checks, directory, bench):
    path = directory / f"{bench}.env.json"
    try:
        record = json.loads(path.read_text())
        problems = [] if record.get("bench") == bench else [f"{path.name} is for another benchmark"]
    except OSError as error:
        problems = [f"{path.name}: {error.strerror}"]
    except ValueError as error:
        problems = [f"{path.name}: {error}"]
    checks.expect(f"{bench} environment record", problems, path.name)


def report_noise(checks, runs, bench):
    """Compare each configuration with itself: odd runs against even runs."""
    gaps = []
    for config, values in runs.items():
        odd = [value for index, value in values.items() if index % 2]
        even = [value for index, value in values.items() if index % 2 == 0]
        if config[6] != "core_clock" and odd and even:
            low, high = sorted((statistics.median(odd), statistics.median(even)))
            gaps.append((high - low) / high if high else 0.0)
    if gaps:
        checks.report("INFO", f"{bench} noise floor",
                      f"odd against even runs differ by {statistics.median(gaps):.1%} "
                      f"at the median configuration and {max(gaps):.1%} at the worst")


def check_core_types_differ(checks, summary, bench):
    """Identical P-core and E-core results usually mean that steering failed."""
    name = f"{bench} P-core and E-core differ"
    if not {"pcore", "ecore"} <= set(core_types(summary)):
        checks.report("SKIP", name, "needs both core types")
        return
    pairs = [(stats, summary.get((*config[:2], "ecore", *config[3:])))
             for config, stats in summary.items()
             if config[2] == "pcore" and config[6] != "core_clock"]
    pairs = [(p, e) for p, e in pairs if e]
    if min((min(p.n, e.n) for p, e in pairs), default=0) < 4:
        checks.report("SKIP", name, "quartiles need at least 4 runs of each")
        return
    distinct = sum(p.q3 < e.q1 or e.q3 < p.q1 for p, e in pairs)
    share = f"interquartile ranges are disjoint in {distinct} of {len(pairs)} configurations"
    checks.expect(name, [] if distinct * 4 >= len(pairs) else [share], share)


def check_l1_latency(checks, summary):
    for core_type in core_types(summary):
        name = f"b1 {core_type} L1 latency"
        clocks = dict(series(summary, core_type, "core_clock"))
        points = [(size, stats.median, stats.median * clocks[size].median)
                  for size, stats in series(summary, core_type, "load_latency")
                  if size <= 16 << 10]
        if not points:
            checks.report("SKIP", name, "no size of 16 KiB or less")
            continue
        shown = ", ".join(f"{size_label(size)} {ns:.2f} ns = {cycles:.1f} cycles"
                          for size, ns, cycles in points)
        if all(0.5 <= ns <= 3 for _, ns, _ in points):
            checks.report("PASS", name, shown)
        elif all(3 <= cycles <= 6 for _, _, cycles in points):
            checks.report("WARN", name, f"{shown}. Outside 0.5 to 3 ns, but the cycle count is "
                                        "normal, so the core ran at a low clock")
        else:
            checks.report("FAIL", name, f"{shown}. Expected 0.5 to 3 ns")


def check_rising(checks, name, points, unit, label):
    """The curve may flatten, but it must not fall below its running maximum."""
    problems, highest = [], 0
    for value, stats in points:
        if stats.median < highest * (1 - TOLERANCE):
            problems.append(f"{label(value)} drops to {stats.median:.3g} {unit} "
                            f"from {highest:.3g}")
        highest = max(highest, stats.median)
    checks.expect(name, problems, f"no drop beyond {TOLERANCE:.0%} over {len(points)} points")


def check_chains(checks, summary, latency_summary, peak):
    for core_type in core_types(summary):
        for variant in variants(summary, "bandwidth"):
            points = series(summary, core_type, "bandwidth", variant)
            check_rising(checks, f"b2 {core_type} {variant} rises with chains", points, "GB/s",
                         lambda chains: f"{chains} chains")
            if peak:
                over = [f"{chains} chains reach {stats.median:.1f} GB/s"
                        for chains, stats in points if stats.median > peak]
                checks.expect(f"b2 {core_type} {variant} below the DRAM peak", over, f"{peak} GB/s")

            name = f"b2 {core_type} {variant} within Little's Law"
            buffer_bytes = int(re.search(r"(\d+)MiB$", variant).group(1)) << 20
            if variant.startswith("chase-thp"):
                # b1 uses base pages, so only this variant's own single chain compares.
                latency = dict(series(summary, core_type, "chain_step", variant)).get(1)
            else:
                latency = dict(series(latency_summary, core_type, "load_latency")).get(buffer_bytes)
            if not latency:
                checks.report("SKIP", name, f"no single-chain latency at {size_label(buffer_bytes)}")
                continue
            over = [f"{chains} chains reach {stats.median:.2f} GB/s, above "
                    f"{chains * 64 / latency.median:.2f}"
                    for chains, stats in points
                    if stats.median > chains * 64 / latency.median * (1 + TOLERANCE)]
            checks.expect(name, over, f"chains x 64 B / {latency.median:.1f} ns, "
                                      f"plus {TOLERANCE:.0%}")


def check_copies(checks, summary, peak):
    for core_type in core_types(summary):
        problems = []
        for variant in variants(summary, "copy_bandwidth"):
            points = series(summary, core_type, "copy_bandwidth", variant)
            for size, stats in points:
                # Every copy moves at least two bytes over the channel per byte copied.
                in_dram = peak and size >= DRAM_SIZE
                limit = peak / 2 if in_dram else IN_CACHE_PEAK_GBS
                if stats.median > limit:
                    problems.append(f"{variant} at {size_label(size)} copies "
                                    f"{stats.median:.1f} GB/s, above {limit:.1f}")
            # Streaming stores go to DRAM at every size, so they are exempt.
            (small, first), (large, last) = points[0], points[-1]
            if variant != "streaming" and last.median > first.median * (1 + TOLERANCE):
                problems.append(f"{variant} is faster at {size_label(large)} "
                                f"than at {size_label(small)}")
        limits = (f"DRAM-sized copies stay below {peak / 2:.1f} GB/s" if peak
                  else "no DRAM peak is known for this host")
        checks.expect(f"b4 {core_type} bandwidth bounds", problems, limits)


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("directory", type=Path, help="for example artifacts/host_b")
    parser.add_argument("--min-runs", type=int, default=11,
                        help="fail a configuration with fewer runs (default 11)")
    parser.add_argument("--dram-peak-gbs", type=float,
                        help="theoretical channel peak; needed when memory is not at rated speed")
    args = parser.parse_args()

    raw_files = sorted(args.directory.glob("*.raw.csv"))
    if not raw_files:
        parser.error(f"no *.raw.csv in {args.directory}")
    try:
        raw = {path.name[:-len(".raw.csv")]: read_raw(path) for path in raw_files}
        hosts = {config[1] for runs in raw.values() for config in runs}
        if len(hosts) != 1:
            raise SchemaError(f"{args.directory} mixes hosts {sorted(hosts)}")
    except SchemaError as error:
        print(f"schema error: {error}", file=sys.stderr)
        return 2

    summaries = {}
    for bench, runs in raw.items():
        summaries[bench] = {config: Stats(list(values.values()))
                            for config, values in runs.items()}
        path = args.directory / f"{bench}.summary.csv"
        write_summary(path, summaries[bench])
        print(f"wrote {path.name} ({len(summaries[bench])} rows)")

    checks = Checks()
    peak = args.dram_peak_gbs or DRAM_PEAK_GBS.get(hosts.pop())
    for bench, summary in summaries.items():
        check_run_counts(checks, summary, bench, args.min_runs)
        check_environment(checks, args.directory, bench)
        report_noise(checks, raw[bench], bench)
        check_core_types_differ(checks, summary, bench)

    latencies = summaries.get("b1-latency-staircase", {})
    check_l1_latency(checks, latencies)
    for core_type in core_types(latencies):
        check_rising(checks, f"b1 {core_type} latency rises with size",
                     series(latencies, core_type, "load_latency"), "ns", size_label)
    check_chains(checks, summaries.get("b2-mlp-chains", {}), latencies, peak)
    check_copies(checks, summaries.get("b4-copy-bandwidth", {}), peak)
    return 1 if checks.failed else 0


if __name__ == "__main__":
    sys.exit(main())
