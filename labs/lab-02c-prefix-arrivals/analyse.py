#!/usr/bin/env python3
"""analyse.py <results-dir>: one table row per case, from the fetched lab02c folder.

The first wave is the first c requests by start time (c from the case name; 16 for the rate
cases). If the cold cache is the cause, the first wave waits much longer than the rest in
"burst", and the gap mostly goes away in "primer". Cache hit is from the engine's own counters.
"""
import csv, json, pathlib, re, statistics, sys

root = pathlib.Path(sys.argv[1])
base = root / "lab02c" if (root / "lab02c").is_dir() else root
hits = {}
if (base / "cache.csv").exists():
    for r in csv.DictReader(open(base / "cache.csv")):
        q, h = int(r["prompt_tokens"] or 0), int(r["cached_tokens"] or 0)
        hits[r["name"]] = 100 * h / q if q else float("nan")


def pct(xs, p):
    xs = sorted(xs)
    return xs[min(len(xs) - 1, round(p / 100 * (len(xs) - 1)))] if xs else float("nan")


print(f"| Case | ok | TTFT p50 | TTFT p95 | First wave p50 | First wave max | Rest p50 | Cache hit |")
print(f"| ---- | -- | -------- | -------- | -------------- | -------------- | -------- | --------- |")
for f in sorted((base / "aiperf").glob("*/**/profile_export.jsonl")):
    name = f.relative_to(base / "aiperf").parts[0]
    recs = []
    for line in open(f):
        d = json.loads(line)
        md, m = d.get("metadata", {}), d.get("metrics", {})
        if md.get("benchmark_phase", "profiling") != "profiling" or d.get("error") or "time_to_first_token" not in m:
            continue
        recs.append((md["request_start_ns"], m["time_to_first_token"]["value"]))
    recs.sort()
    ttft = [t for _, t in recs]
    c = int(re.search(r"-c(\d+)$", name).group(1)) if re.search(r"-c(\d+)$", name) else 16
    first, rest = ttft[:c], ttft[c:]
    print(f"| {name} | {len(ttft)} | {pct(ttft, 50):,.0f} | {pct(ttft, 95):,.0f} | {pct(first, 50):,.0f} | "
          f"{max(first, default=float('nan')):,.0f} | {pct(rest, 50):,.0f} | {hits.get(name, float('nan')):.1f}% |")
print("\nTimes in ms. Cache hit = cached prompt tokens / prompt tokens over the whole case, primer request included.")
