#!/usr/bin/env python3
"""Scores another tool's answers (ChatGPT's JSON array) against eval/competitor/key.csv, and prints Due's score on the same rows.

  python3 eval/tools/score_competitor.py chatgpt.json            # a file with the JSON ChatGPT returned (code fences are fine)
  python3 eval/tools/score_competitor.py chatgpt.json --show     # also list every miss
  python3 eval/tools/score_competitor.py todoist.json --observed  # answers from a computer-use agent that recorded what the app saved
  ... --shift-days 7   # the test was run a whole number of weeks after Dec 1, 2026 (today-relative sentences move with it)

Rules (the same for every tool, written before any tool was scored):
  - schedule right = kind, date and time all match the key (date and time only where the key has them).
  - fully right    = schedule right, plus: category in the key's accepted set; reminders equal when the sentence states reminders;
                     length equal when the sentence states one (a time range or "30 min"); weekly repeat when the key says weekly.
  - questions: if the key says a question is right, asking is correct and the entry is not scored; if the key says no question,
    the best-guess entry is scored and an unnecessary question is counted separately, not as a failure.
Lengths the sentence never states (the key may hold a typical length) are not scored, because no tool can know them."""
import csv, datetime as dt, glob, json, os, re, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from relabel import relabel
HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
KEY = os.path.join(HERE, "competitor", "key.csv")
STATED_LEN = re.compile(r"\d+\s*(?:min|mins|minutes|hr|hrs|hour|hours)\b|\d{1,2}(?::\d{2})?\s*(?:am|pm)?\s*-\s*\d{1,2}(?::\d{2})?\s*(?:am|pm)", re.I)
STATED_REM = re.compile(r"\bremind", re.I)

def load_answers(path):
    t = open(path).read()
    m = re.search(r"\[.*\]", t, re.S)
    arr = json.loads(m.group(0) if m else t)
    return {int(o["id"]): o for o in arr}

def from_observed(o):
    """Turns what a task app recorded (due_date, due_time, recurrence, ...) into the answer format used for scoring."""
    d, t = o.get("due_date"), o.get("due_time")
    rec = (o.get("recurrence") or "none").lower()
    repeat = "none" if rec in ("", "none", "no") else ("daily" if "day" in rec and "every other" not in rec and not re.search(r"mon|tue|wed|thu|fri|sat|sun", rec) else ("weekly" if re.search(r"week|mon|tue|wed|thu|fri|sat|sun", rec) else ("monthly" if "month" in rec else "yearly" if "year" in rec else "none")))
    rem = []
    for r in (o.get("reminders") or []):
        m = re.search(r"(\d+)\s*(minute|min|hour|hr|day|week)", str(r).lower())
        if m: rem.append(int(m.group(1)) * {"minute": 1, "min": 1, "hour": 60, "hr": 60, "day": 1440, "week": 10080}[m.group(2)])
    return {"id": o["id"], "kind": "timed" if (d and t) else ("date_only" if d else "ongoing"), "title": o.get("title"), "category": o.get("project_or_label"),
            "date": d, "time": t, "duration_min": o.get("duration_min"), "reminders_min": rem, "repeat": repeat, "ask": bool(o.get("asked")), "_observed": True, "entered_at": o.get("entered_at")}

def shift_key(k, days):
    """Moves the key's dates by a whole number of weeks (so weekday words still mean the same thing) for sentences that are relative to today."""
    import datetime as dt
    rel = re.search(r"\b(today|tmrw|tomorrow|tn|tonight|later|this weekend|mon|tue|tues|wed|thu|thur|thurs|fri|sat|sun|monday|tuesday|wednesday|thursday|friday|saturday|sunday|next)\b", k["input"], re.I)
    if days and rel and not re.search(r"\d{1,2}/\d{1,2}|\bdec\b|\bfeb\b", k["input"], re.I) and k["date"]:
        k = dict(k); k["date"] = (dt.date.fromisoformat(k["date"]) + dt.timedelta(days=days)).isoformat()
    return k

def norm_time(t):
    if not t: return ""
    m = re.match(r"(\d{1,2}):(\d{2})", str(t)); return f"{int(m.group(1)):02d}:{m.group(2)}" if m else str(t)

def score_row(k, a):
    """Returns dict of booleans for one row, or None if the answer is missing."""
    if a is None: return None
    sa = k["should_ask"] == "1"
    asked = bool(a.get("ask"))
    out = {"asked": asked, "should_ask": sa, "unneeded": asked and not sa}
    if sa and asked: out.update(schedule=True, full=True, scored=False); return out
    kind_ok = a.get("kind") == k["kind"]
    date_ok = (k["kind"] == "ongoing") or (a.get("date") == k["date"])
    time_ok = (k["kind"] != "timed") or (norm_time(a.get("time")) == k["time"])
    sched = kind_ok and date_ok and time_ok
    cats = set(k["category"].split("/")) if k["category"] else {"Personal", "CS2680", "Recruiting"}
    cat_ok = a.get("category") in cats
    # A task app has projects and labels, not Due's three categories: category is only scored when the tool filed the entry under one of those names.
    if a.get("_observed") and str(a.get("category") or "").lower() not in {"personal", "cs2680", "recruiting"}: cat_ok = True
    elif a.get("_observed"): cat_ok = str(a.get("category")).lower() in {c.lower() for c in cats}
    rem_ok = True
    if STATED_REM.search(k["input"]) and k["reminders_min"] not in ("", "default") and k["kind"] == "timed":
        rem_ok = sorted(a.get("reminders_min") or []) == sorted(int(x) for x in k["reminders_min"].split())
    len_ok = True
    if k["kind"] == "timed" and k["duration_min"] and STATED_LEN.search(k["input"]): len_ok = a.get("duration_min") == int(k["duration_min"])
    rep_ok = True
    if k["repeat"] == "weekly": rep_ok = a.get("repeat") == "weekly"
    out.update(schedule=sched, full=sched and cat_ok and rem_ok and len_ok and rep_ok, scored=True, kind=kind_ok, date=date_ok, time=time_ok, cat=cat_ok, rem=rem_ok, len=len_ok, rep=rep_ok)
    return out

def due_rows(day=None):
    """Due's results on the same rows, from the saved runs, scored with the same rules."""
    key = list(csv.DictReader(open(KEY))); res = {}
    same_day = sorted(glob.glob(os.path.join(HERE, "runs", f"*_duenow-{day}"))) if day else []
    if same_day:
        for l in open(os.path.join(same_day[-1], "results.jsonl")):
            r = json.loads(l); res[(r["stratum"], r["input"])] = r
    else:
        if day and day != "2026-12-01": print(f"(Due was not run on {day}; its numbers are for 2026-12-01 13:00. Run eval/tools/run_due_for_date.sh {day}T12:00 for a same-day comparison.)")
        for lab, setname in (("real18-after-fixes", "real"), ("style-after-fixes", "synthetic")):
            d = sorted(glob.glob(os.path.join(HERE, "runs", f"*_{lab}")))[-1]
            for l in open(os.path.join(d, "results.jsonl")):
                r = json.loads(l); res[(setname, r["input"])] = r
    out = {}
    for k in key:
        r = res.get((k["set"], k["input"]))
        if not r: continue
        sa = k["should_ask"] == "1"
        o = {"asked": r["asked"], "should_ask": sa, "unneeded": r["asked"] and not sa}
        if sa and r["asked"]: o.update(schedule=True, full=True, scored=False)
        else:
            sched = r["kindOK"] and r["dateOK"] and r["timeOK"]
            len_ok = r["durationOK"] if (k["kind"] == "timed" and k["duration_min"] and STATED_LEN.search(k["input"])) else True
            rem_ok = r["remindersOK"] if (STATED_REM.search(k["input"]) and k["reminders_min"] not in ("", "default") and k["kind"] == "timed") else True
            o.update(schedule=sched, full=sched and r["categoryOK"] and rem_ok and len_ok, scored=True)
        out[int(k["id"])] = o
    return out

def summarize(name, rows, keyrows):
    n = len(rows); sched = sum(1 for r in rows.values() if r["schedule"]); full = sum(1 for r in rows.values() if r["full"])
    unneeded = sum(1 for r in rows.values() if r["unneeded"]); asked = sum(1 for r in rows.values() if r["asked"])
    print(f"{name:10s} schedule right {sched:3d}/{n} ({sched/n:.1%})   fully right {full:3d}/{n} ({full/n:.1%})   asked {asked}   unnecessary questions {unneeded}")
    for s in ("real", "synthetic"):
        ids = [int(k["id"]) for k in keyrows if k["set"] == s and int(k["id"]) in rows]
        if ids: print(f"{'':10s}   {s:9s} schedule {sum(rows[i]['schedule'] for i in ids)}/{len(ids)}   fully {sum(rows[i]['full'] for i in ids)}/{len(ids)}")

if __name__ == "__main__":
    if len(sys.argv) < 2: raise SystemExit(__doc__)
    key = list(csv.DictReader(open(KEY))); ans = load_answers(sys.argv[1])
    if "--observed" in sys.argv: ans = {i: from_observed(o) for i, o in ans.items()}
    shift = int(sys.argv[sys.argv.index("--shift-days") + 1]) if "--shift-days" in sys.argv else 0
    if shift % 7: raise SystemExit("--shift-days must be a multiple of 7 (weekday words only line up a whole number of weeks apart). Run the test on Dec 1 or Dec 8, or ask for a regenerated key.")
    key = [shift_key(k, shift) for k in key]
    mine = {}; days = set()
    for k in key:
        a = ans.get(int(k["id"]))
        if a and a.get("entered_at"):
            try:
                when = dt.datetime.fromisoformat(str(a["entered_at"]).replace(" ", "T")[:16]); days.add(when.date().isoformat())
                k = relabel(k, when)
            except ValueError: pass
        r = score_row(k, a)
        if r is not None: mine[int(k["id"])] = r
    missing = [k["id"] for k in key if int(k["id"]) not in mine]
    if missing: print("MISSING answers for ids:", ", ".join(missing))
    print(f"{len(mine)} of {len(key)} sentences answered" + (f"; entered on {', '.join(sorted(days))}: sentences that depend on today's date were re-derived for that day" if days else "; no entered_at given, so the key for 2026-12-01 13:00 was used"))
    print()
    summarize("other tool", mine, key)
    try: summarize("Due", due_rows(sorted(days)[0] if len(days) == 1 else None), key)
    except Exception as e: print("Due results not available:", e)
    if "--show" in sys.argv:
        print("\nMisses of the other tool (fully wrong):")
        for k in key:
            r = mine.get(int(k["id"]))
            if r and not r["full"]:
                a = ans.get(int(k["id"]), {}); print(f"  {k['id']:>2}. {k['input'][:70]}\n      key: {k['kind']} {k['date']} {k['time']} {k['category']}   got: {a.get('kind')} {a.get('date')} {a.get('time')} {a.get('category')}" + ("   (asked)" if r["asked"] else ""))
