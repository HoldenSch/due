#!/usr/bin/env python3
"""Self-consistency as an ask signal. Joins eval/runs/*_agree-<set>/agree.jsonl (the parse at temperature 0 plus K samples at temperature 0.8)
with the newest live scored run of the same set, over rows the rules did NOT already ask about, and reports how well "the samples disagree
with the normal parse" predicts a wrong saved entry. Prints a table; writes eval/agree_results.json."""
import json, glob, os, collections
HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__))); RUNS = os.path.join(HERE, "runs")
def newest(pattern):
    hits = sorted(glob.glob(os.path.join(RUNS, pattern))); return hits[-1] if hits else None
rows = []
for d in sorted(glob.glob(os.path.join(RUNS, "*_agree-*"))):
    stem = d.split("_agree-")[1]
    live = newest(f"*_final-{stem}")
    if not live or not os.path.exists(os.path.join(d, "agree.jsonl")): continue
    scored = {}
    for l in open(os.path.join(live, "results.jsonl")):
        r = json.loads(l); scored[r["input"]] = r
    seen = set()
    for l in open(os.path.join(d, "agree.jsonl")):
        a = json.loads(l)
        if a["input"] in seen: continue
        seen.add(a["input"])
        r = scored.get(a["input"])
        if not r or "error" in a or len(a.get("samples", [])) < 1 or "ref" not in a: continue
        sig = lambda s: s.split("|")[:3]
        sched = sum(1 for s in a["samples"] if sig(s) != sig(a["ref"]))
        cat = sum(1 for s in a["samples"] if s.split("|")[3] != a["ref"].split("|")[3])
        rows.append(dict(set=stem, input=a["input"], k=len(a["samples"]), sched=sched, cat=cat, asked=r["asked"], wrong=not r["finalCorrect"],
                         silent=r["silentError"], sched_wrong=not (r["kindOK"] and r["dateOK"] and r["timeOK"])))
pool = [r for r in rows if not r["asked"]]
print(f"rows with complete agreement data: {len(rows)}; not asked by the rules: {len(pool)}")
if not pool: raise SystemExit
W = [r for r in pool if r["wrong"]]; S = [r for r in pool if r["silent"]]; SW = [r for r in pool if r["sched_wrong"]]
print(f"wrong {len(W)} ({len(W)/len(pool):.1%}), schedule-wrong {len(SW)}, silent {len(S)}")
out = {"n": len(pool), "wrong": len(W), "schedule_wrong": len(SW), "silent": len(S), "thresholds": []}
print("signal: >=t of K samples differ from the normal parse in kind, day or time")
print("  t | asks on | schedule-wrong caught | all-wrong caught | silent caught | wrong rate when flagged vs not")
for t in (1, 2):
    fl = [r for r in pool if r["sched"] >= t]; nf = [r for r in pool if r["sched"] < t]
    def share(rs, key): return sum(1 for r in rs if r[key]) 
    sw_c, w_c, s_c = share(fl, "sched_wrong"), share(fl, "wrong"), share(fl, "silent")
    wr_f = share(fl, "wrong") / max(len(fl), 1); wr_n = share(nf, "wrong") / max(len(nf), 1)
    print(f" {t} | {len(fl)/len(pool):6.1%} | {sw_c}/{len(SW)} ({sw_c/max(len(SW),1):.0%}) | {w_c}/{len(W)} ({w_c/max(len(W),1):.0%}) | {s_c}/{len(S)} | {wr_f:.0%} vs {wr_n:.0%}")
    out["thresholds"].append(dict(t=t, flagged=len(fl), schedule_wrong_caught=sw_c, wrong_caught=w_c, silent_caught=s_c))
json.dump(out, open(os.path.join(HERE, "agree_results.json"), "w"), indent=1)
