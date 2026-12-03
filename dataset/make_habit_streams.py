#!/usr/bin/env python3
"""Seeded generator for the habit streams: simulated users with hidden habits (a usual length and reminders per topic).
Early occurrences of a habit mostly state the value ("gym thu 6pm for 45 min"); later ones mostly leave it out, and the gold label is the usual value.
Strata: habit (stable), shift (the habit changes halfway), mixed (a topic whose length varies, so no habit), oneoff (single items in the same categories).
Gold for mixed and one-off rows is what the sentence states, else the built-in default (60 min, remind 60 min before)."""
import csv, random, os
HERE = os.path.dirname(os.path.abspath(__file__))
DAYS = ["mon","tue","wed","thu","fri","sat"]   # no "sun": typed on a Sunday it is ambiguous (today or next week)
TIMES = ["8am","9am","10am","11am","1pm","2pm","3pm","4pm","5pm","6pm","7pm"]
NAMES = ["priya","sam","jordan","maya","alex","lee","dana","omar","kim","noah","ines","raj"]
def rem_phrase(m):
    return f"remind me {m//1440} day before" if m % 1440 == 0 else f"remind me {m} min before"
USERS = {
 "P": dict(cat="Personal", habit=[("gym",45,30),("study group",90,120),("piano lesson",30,1440),("standup",15,10),("lab meeting",75,15)],
           shift=("yoga",60,75,20), mixed=("coffee with",[30,45,60,90]), oneoff=["dentist","haircut","car service","meet advisor","passport appointment","eye exam"]),
 "Q": dict(cat="Personal", habit=[("soccer practice",90,45),("pta meeting",45,1440),("date night",150,120),("standup",30,10),("book club",120,180)],
           shift=("swim lesson",30,45,15), mixed=("call with",[15,30,45,60]), oneoff=["parent teacher conference","dentist","oil change","pediatrician","tax appointment","vet"]),
 "R": dict(cat="CS2680", habit=[("section",50,30),("office hours",120,15),("reading group",90,180),("advisor sync",30,10),("grading session",180,60)],
           shift=("run club",45,60,20), mixed=("meeting with",[20,30,45,60]), oneoff=["dentist","dmv","haircut","thesis committee","career fair","passport photo"]),
}
USUAL_TIME = {"gym":"18:00","study group":"19:00","piano lesson":"16:00","standup":"09:30","lab meeting":"14:00","yoga":"07:30","soccer practice":"17:00","pta meeting":"19:30",
              "date night":"19:00","book club":"20:00","swim lesson":"16:30","section":"11:00","office hours":"15:00","reading group":"13:00","advisor sync":"10:00","grading session":"10:00","run club":"06:30"}
def clock(hm):
    h, m = map(int, hm.split(":")); return f"{h % 12 or 12}{'' if m == 0 else ':%02d' % m}{'am' if h < 12 else 'pm'}"
def build(user, seed, with_times=False):
    rng = random.Random(seed); u = USERS[user]; plan = []
    for topic, dur, rem in u["habit"]:
        for k in range(11): plan.append(("habit", topic, dur, rem, k))
    t, d0, d1, n = u["shift"]
    for k in range(n): plan.append(("shift", t, d0 if k < n // 2 else d1, 60, k))
    for k in range(14): plan.append(("mixed", u["mixed"][0], rng.choice(u["mixed"][1]), 60, k))
    for t in u["oneoff"]: plan.append(("oneoff", t, 60, 60, 0))
    # keep each topic's own order, interleave topics at random
    by = {}
    for p in plan: by.setdefault((p[0], p[1]), []).append(p)
    order = [key for key, v in by.items() for _ in v]; rng.shuffle(order)
    seen = {}; rows = []
    for key in order:
        s, topic, dur, rem, _ = by[key][seen.get(key, 0)]; k = seen.get(key, 0); seen[key] = k + 1
        early = k < 4
        say_dur = dur != 60 and rng.random() < (0.8 if early else 0.12)
        say_rem = rem != 60 and rng.random() < (0.55 if early else 0.08)
        if s == "mixed": say_dur = rng.random() < 0.7        # a mixed topic states its own length most times
        if s == "oneoff": say_dur = False
        who = f" {rng.choice(NAMES)}" if s == "mixed" else ""
        usual = USUAL_TIME.get(topic) if with_times and s in ("habit", "shift") else None
        if usual:
            # the first few occurrences state the usual time; later ones usually leave it out
            time_txt = f" {clock(usual)}" if (k < 4 or rng.random() < 0.35) else ""
            text = f"{topic} {rng.choice(DAYS)}{time_txt}"; gold_time = usual
        else:
            d_txt = rng.choice(DAYS); t_txt = rng.choice(TIMES); text = f"{topic}{who} {d_txt} {t_txt}"
            h = int(t_txt.rstrip("apm").split(":")[0]); gold_time = f"{(h % 12) + (12 if t_txt.endswith('pm') else 0):02d}:00"
        if say_dur: text += f" for {dur} min" if rng.random() < .5 else f" {dur} min"
        if say_rem: text += f", {rem_phrase(rem)}"
        gold_dur = dur if (say_dur or s in ("habit","shift")) else 60
        gold_rem = rem if (say_rem or s in ("habit","shift")) else 60
        rows.append([text, s, "timed", u["cat"], "", gold_time if with_times else "", gold_dur, gold_rem, 0, "", ""])
    return rows
for i, user in enumerate(USERS):
    rows = build(user, 9100 + i, with_times=True)
    with open(os.path.join(HERE, f"habit_time_stream_user{user}.csv"), "w", newline="") as f:
        w = csv.writer(f); w.writerow(["input","stratum","kind","category","date","time","duration_min","reminders_min","should_ask","ask_reason","answer_if_asked"]); w.writerows(rows)
    print("time stream", user, len(rows), sum(1 for r in rows if r[1] in ("habit","shift") and not any(x in r[0] for x in ("am","pm"))), "rows without a time")
for i, user in enumerate(USERS):
    rows = build(user, 4242 + i)
    with open(os.path.join(HERE, f"habit_stream_user{user}.csv"), "w", newline="") as f:
        w = csv.writer(f); w.writerow(["input","stratum","kind","category","date","time","duration_min","reminders_min","should_ask","ask_reason","answer_if_asked"]); w.writerows(rows)
    print(user, len(rows), rows[0][0], "|", rows[1][0])
