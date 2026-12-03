#!/usr/bin/env python3
"""Re-derives the answer key for sentences that depend on today's date ("tmrw", "friday", "every tuesday"), for any day the test is run.
The key in eval/competitor/key.csv was written for Tuesday 2026-12-01 13:00. A tool tested on another day sees different dates, so each
affected row is re-derived with explicit rules, using the day (and time) the sentence was actually entered. Checked by reproducing the
original key exactly for 2026-12-01 13:00 (tests: `python3 eval/tools/relabel.py`)."""
import csv, datetime as dt, os

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
# id -> rule. Weekdays are Monday=0 .. Sunday=6.
#   off n          n days from today
#   wd w           a bare weekday: the next one; if today is that weekday the sentence is ambiguous (ask) and means a week out
#   next w         "next <weekday>": today is that weekday -> a week out, no question; the weekday is later this (Sunday-start) week -> ask, the one after; else the upcoming one
#   rec days hhmm  a repeating item: first occurrence (today only if its time has not passed)
#   recdate days   a repeating all-day item
#   weekend        the coming Saturday
RULES = {2: ("next", 1), 3: ("wd", 0), 4: ("off", 1), 5: ("off", 1), 6: ("off", 0), 7: ("off", 0), 8: ("off", 1), 9: ("off", 0), 10: ("wd", 0), 14: ("off", 1),
         16: ("rec", [1], "11:55"), 20: ("wd", 3), 23: ("off", 1), 35: ("wd", 3), 40: ("off", 1), 53: ("wd", 4), 54: ("wd", 2), 56: ("off", 1), 59: ("wd", 3),
         60: ("rec", [0, 2, 4], "07:00"), 61: ("rec", [6], "20:00"), 62: ("rec", [3], "17:00"), 63: ("recdate", [5]), 64: ("rec", [1], "12:30"), 65: ("weekend",),
         66: ("off", 0), 67: ("off", 1), 68: ("off", 0), 69: ("off", 1), 70: ("off", 1), 72: ("wd", 1), 74: ("next", 4), 78: ("off", 1)}

def _week_start(d):  # Sunday-start week, as the app uses
    return d - dt.timedelta(days=(d.weekday() + 1) % 7)

def relabel(k, now):
    """Returns a copy of key row k with date and should_ask re-derived for `now` (a datetime)."""
    rule = RULES.get(int(k["id"]))
    if not rule: return dict(k)
    k = dict(k); today = now.date(); wd = today.weekday(); ask = False
    kind = rule[0]
    if kind == "off": d = today + dt.timedelta(days=rule[1])
    elif kind == "wd":
        w = rule[1]
        if wd == w: d, ask = today + dt.timedelta(days=7), True
        else: d = today + dt.timedelta(days=(w - wd) % 7)
    elif kind == "next":
        w = rule[1]
        if wd == w: d = today + dt.timedelta(days=7)
        else:
            up = today + dt.timedelta(days=(w - wd) % 7)
            if _week_start(up) == _week_start(today): d, ask = up + dt.timedelta(days=7), True
            else: d = up
    elif kind in ("rec", "recdate"):
        days = rule[1]; hhmm = rule[2] if kind == "rec" else None
        d = None
        for i in range(0, 8):
            c = today + dt.timedelta(days=i)
            if c.weekday() in days and (i > 0 or hhmm is None or hhmm > now.strftime("%H:%M")): d = c; break
    elif kind == "weekend":
        d = today + dt.timedelta(days=(5 - wd) % 7 if wd != 6 else 6)
    k["date"] = d.isoformat(); k["should_ask"] = "1" if ask else "0"
    if ask: k["answer_if_asked"] = d.strftime("%b ") + str(d.day)          # the scripted answer: the day the sentence means
    elif k["should_ask"] == "0" and int(k["id"]) in (54, 72, 74): k["answer_if_asked"] = ""
    return k

def write_gold(now, out):
    """Writes a due-eval label file for `now` from the re-derived key (for running Due on the same day as the other tools)."""
    key = [relabel(k, now) for k in csv.DictReader(open(os.path.join(HERE, "competitor", "key.csv")))]
    with open(out, "w", newline="") as f:
        w = csv.writer(f); w.writerow(["input", "stratum", "kind", "category", "date", "time", "duration_min", "reminders_min", "should_ask", "ask_reason", "answer_if_asked", "repeat", "title"])
        for k in key: w.writerow([k["input"], k["set"], k["kind"], k["category"], k["date"], k["time"], k["duration_min"], k["reminders_min"] or "default", k["should_ask"], "", k["answer_if_asked"], k["repeat"], ""])

if __name__ == "__main__" and len(__import__("sys").argv) > 2 and __import__("sys").argv[1] == "--gold":
    write_gold(dt.datetime.fromisoformat(__import__("sys").argv[2]), __import__("sys").argv[3]); raise SystemExit
if __name__ == "__main__":
    key = list(csv.DictReader(open(os.path.join(HERE, "competitor", "key.csv"))))
    base = dt.datetime(2026, 12, 1, 13, 0); bad = 0
    for k in key:
        r = relabel(k, base)
        if (r["date"], r["should_ask"]) != (k["date"], k["should_ask"]): bad += 1; print("MISMATCH", k["id"], k["input"][:50], "| original", k["date"], k["should_ask"], "| derived", r["date"], r["should_ask"])
    print(f"reproduces the original key for {len(key) - bad} of {len(key)} rows at 2026-12-01 13:00")
    for day in (dt.datetime(2026, 12, 2, 2, 0), dt.datetime(2026, 12, 2, 14, 0)):
        print("\nfor", day.isoformat(timespec="minutes"), "changes:", sum(1 for k in key if relabel(k, day)["date"] != k["date"]), "dates,", sum(1 for k in key if relabel(k, day)["should_ask"] != k["should_ask"]), "ask flags")
