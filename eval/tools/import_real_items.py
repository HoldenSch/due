#!/usr/bin/env python3
"""Turns the filled-in real-items spreadsheet (dataset/real_items_template.xlsx, Items sheet) into label files and optionally scores them.

  python3 import_real_items.py FILLED.xlsx --out dataset/real            # writes real_tune_<date>.csv / real_test_<date>.csv per 'date typed'
  python3 import_real_items.py FILLED.xlsx --out dataset/real --run ../Due/.build/debug/due-eval   # also scores them

Needs openpyxl (not in the system Python; `python3 -m venv v && v/bin/pip install openpyxl`).
Rows with an empty sentence are skipped. 'now' for a row is its 'Date typed' at 12:00 unless a time follows the date ("2026-12-01 21:30").
Blindness: with --run, misses are printed for the 'tune' rows only; for 'test' rows only the counts are printed. Run it once on the test rows, at the end."""
import argparse, csv, collections, os, re, subprocess, sys, json, glob, datetime
from openpyxl import load_workbook

KIND = {"event": "timed", "deadline": "timed", "date only": "date_only", "ongoing note": "ongoing"}
ap = argparse.ArgumentParser(); ap.add_argument("xlsx"); ap.add_argument("--out", default="dataset/real"); ap.add_argument("--run"); ap.add_argument("--runs-dir", default="eval/runs")
a = ap.parse_args()
ws = load_workbook(a.xlsx, data_only=True)["Items"]
head = [str(c.value or "").strip() for c in ws[1]]
def col(prefix): return next(i for i, h in enumerate(head) if h.lower().startswith(prefix.lower()))
C = dict(set=col("Set"), text=col("What you typed"), typed=col("Date typed"), kind=col("Kind"), date=col("Date wanted"), time=col("Time wanted"), dur=col("Length"), rem=col("Reminders"),
         cat=col("Category"), rep=col("Repeats"), ask=col("Should Due ask"), ans=col("If asked"), title=col("Title wanted"))
def cell(r, k):
    v = r[C[k]].value
    if v is None: return ""
    if hasattr(v, "strftime"): return v.strftime("%Y-%m-%d") if k in ("typed", "date") else v.strftime("%H:%M")
    return str(v).strip()
groups = collections.defaultdict(list); problems = []
for n, r in enumerate(ws.iter_rows(min_row=2), 2):
    text = cell(r, "text")
    if not text: continue
    kind = KIND.get(cell(r, "kind").lower(), "")
    typed = cell(r, "typed")
    if not kind: problems.append(f"row {n}: pick a Kind"); continue
    if not re.match(r"\d{4}-\d{2}-\d{2}", typed): problems.append(f"row {n}: Date typed must start yyyy-mm-dd (got '{typed}')"); continue
    ask = cell(r, "ask").lower() == "yes"
    if kind != "ongoing" and not ask and not re.match(r"\d{4}-\d{2}-\d{2}$", cell(r, "date")): problems.append(f"row {n}: Date wanted must be yyyy-mm-dd (got '{cell(r, 'date')}')"); continue
    cat = cell(r, "cat"); cats = "Personal/CS2680/Recruiting" if cat in ("", "Other") else cat
    rem = re.sub(r"[,;]\s*", " ", cell(r, "rem")).strip()
    rep = cell(r, "rep").lower(); rep = "" if rep in ("", "none") else rep
    now = typed if " " in typed else typed + " 12:00"
    groups[(cell(r, "set") or "tune", now[:10], now[11:16] or "12:00")].append([text, cell(r, "set") or "tune", kind, cats, cell(r, "date"), cell(r, "time")[:5], cell(r, "dur") if kind == "timed" else "", rem or "default",
                                                                                 "1" if ask else "0", "", cell(r, "ans"), rep, cell(r, "title")])
for p in problems: print("PROBLEM:", p)
os.makedirs(os.path.dirname(a.out) or ".", exist_ok=True)
files = []
for (st, day, hm), rows in sorted(groups.items()):
    f = f"{a.out}_{st}_{day}_{hm.replace(':', '')}.csv"
    with open(f, "w", newline="") as fh:
        w = csv.writer(fh); w.writerow(["input","stratum","kind","category","date","time","duration_min","reminders_min","should_ask","ask_reason","answer_if_asked","repeat","title"]); w.writerows(rows)
    files.append((st, day, hm, f, len(rows)))
tot = collections.Counter()
for st, _, _, _, n in files: tot[st] += n
print(f"wrote {len(files)} files; rows: {dict(tot)}; problems: {len(problems)}")
if a.run:
    pooled = {"tune": [0, 0], "test": [0, 0]}
    for st, day, hm, f, n in files:
        label = f"real-{st}-{day}-{hm.replace(':', '')}"
        subprocess.run([a.run, "--gold", f, "--label", label, "--now", f"{day}T{hm}", "--model", "standard", "--fallback", "expert", "--concurrency", "2", "--max-rpm", "40"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        d = sorted(glob.glob(os.path.join(a.runs_dir, f"*_{label}")))[-1]
        rows = [json.loads(l) for l in open(os.path.join(d, "results.jsonl"))]
        pooled[st][0] += sum(r["finalCorrect"] for r in rows); pooled[st][1] += len(rows)
        if st == "tune":
            for r in rows:
                if not r["finalCorrect"]: print("MISS", r["input"][:80], "| expected", r["expected"], "| got", r["predicted"][:60], "(asked)" if r["asked"] else "")
    for st in ("tune", "test"):
        k, n = pooled[st]
        if n: print(f"{st}: {k}/{n} exact ({k/n:.1%})" + ("   <- quote this one only after all fixes are done" if st == "test" else ""))
