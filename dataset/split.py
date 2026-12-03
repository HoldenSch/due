#!/usr/bin/env python3
"""Split a labeled CSV into dev and test halves, stratified by the `stratum` column.

Usage: python3 split.py my_labels.csv            (writes my_labels.dev.csv and my_labels.test.csv)
Fixed seed, so the split is reproducible. Tune against the dev half only; run the test half once, last.
"""
import csv, random, sys, collections

src = sys.argv[1]
rows = list(csv.reader(open(src, newline="", encoding="utf-8")))
header, body = rows[0], [r for r in rows[1:] if r and not r[0].upper().startswith("EXAMPLE")]
si = header.index("stratum")
by = collections.defaultdict(list)
for r in body:
    by[r[si]].append(r)
rng = random.Random(2680)
dev, test = [], []
for k in sorted(by):
    g = by[k][:]
    rng.shuffle(g)
    cut = (len(g) + 1) // 2
    dev += g[:cut]; test += g[cut:]
stem = src[:-4] if src.endswith(".csv") else src
for name, part in (("dev", dev), ("test", test)):
    with open(f"{stem}.{name}.csv", "w", newline="", encoding="utf-8") as f:
        w = csv.writer(f); w.writerow(header); w.writerows(part)
    print(f"{stem}.{name}.csv: {len(part)} rows")
