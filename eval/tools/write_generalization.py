#!/usr/bin/env python3
"""Renders eval/GENERALIZATION.md from run summaries so every number in it comes from a file under eval/runs/.
    python3 tools/write_generalization.py
"""
import glob, json, os
HERE = os.path.dirname(os.path.abspath(__file__))
RUNS = os.path.join(HERE, "..", "runs")

def summ(label):
    hits = sorted(glob.glob(os.path.join(RUNS, "*_" + label)))
    return json.load(open(os.path.join(hits[-1], "summary.json"))) if hits else None

def final_of(stem):
    """The final-code run for a set. Falls back to the shipped-policy comparison run, then to a replay of saved cloud outputs
    through the final code (scored on schedule only: duration and reminders are not in the saved outputs)."""
    s = summ("final-" + stem)
    if s: return s, ""
    s = summ("bare3-guess-" + stem)
    if s: return s, ""
    s = summ("replay-" + stem)
    return (s, "*") if s else (None, "")

def pct(s, key="finalAccuracy"):
    return f"{s[key]*100:.1f}%" if s else "n/a"

# (title, author, file stem, first-look label, scoring note, was it unseen at first look)
SETS = [
    ("dev (tuned)", "Claude", "dev_claude", None, "", False),
    ("hard (tuned)", "Claude", "dev_hard_claude", None, "", False),
    ("holdout", "Claude (dev author)", "holdout_claude", "holdout-firstlook", "", True),
    ("holdout2: phone-typing student", "subagent", "holdout2_agent", "holdout2-firstlook", "", True),
    ("holdout3: formal, wordy", "subagent", "holdout3_agent", "holdout3-firstlook", "", True),
    ("holdout4: pasted emails, syllabi, Slack", "subagent", "holdout4_agent", "holdout4-firstlook", "", True),
    ("for Holden (114 rows)", "Claude, at Holden's request", "mine_claude_for_holden", "mine-firstlook", "", True),
    ("p5: voice dictation", "subagent", "p5_dictation_agent", "p5_dictation-firstlook", "", True),
    ("p6: nurse and parent", "subagent", "p6_adult_agent", "p6_adult-firstlook", "category ignored", True),
    ("p7: day-first (UK, India, Australia)", "subagent", "p7_dayfirst_agent", "p7-dayfirst-firstlook", "day-first order", True),
    ("p8: software engineer", "subagent", "p8_swe_agent", "p8_swe-firstlook", "category ignored", True),
    ("p9: telegraphic notes", "subagent", "p9_telegraphic_agent", "p9_telegraphic-firstlook", "", True),
    ("q1: voice assistant, 2nd author", "subagent", "q1_voice_agent", "q1-firstlook", "", True),
    ("q2: day-first, 2nd author", "subagent", "q2_dayfirst_agent", "q2-firstlook-df", "day-first order", True),
    ("q3: teacher and coach", "subagent", "q3_teacher_agent", "q3-firstlook", "category ignored", True),
    ("q4: calendar invites and notices", "subagent", "q4_invite_agent", "q4-firstlook", "category ignored", True),
    ("q5: non-native phrasing and typos", "subagent", "q5_esl_agent", "q5-firstlook", "", True),
    ("r1: retiree", "subagent", "r1_retiree_agent", "r1-firstlook", "category ignored; first look is on code that had seen no r-set", True),
    ("r2: freelancer", "subagent", "r2_freelancer_agent", "r2-firstlook", "category ignored; as r1", True),
    ("r3: high-school student", "subagent", "r3_highschool_agent", "r3-firstlook", "as r1", True),
    ("r4: travel itineraries", "subagent", "r4_travel_agent", "r4-firstlook", "category ignored; as r1", True),
    ("r5: keyboard and autocorrect damage", "subagent", "r5_autocorrect_agent", "r5-firstlook", "as r1", True),
]

out = ["# Generalization results (generated)", "",
       "Rendered by `python3 tools/write_generalization.py` from `eval/runs/*/summary.json`. Do not edit by hand.", "",
       "`first look` is the first run of the code on that set (the code as it stood when the set arrived). `final` is the shipped code on the same set after fixing the classes of phrasing the misses showed, so it is optimistic wherever the set was looked at.",
       "`on-device only` is Apple's on-device model alone (the offline fallback), same code and scoring. Every set was written by Claude or a Claude subagent; none is human-labeled. Rows are scored on kind, date, time, duration, reminders and whether the question was needed (category too, unless marked).", "",
       "| set | author | n | first look | final | on-device only | q/item | unnecessary asks | silent errors | note |", "|---|---|---|---|---|---|---|---|---|---|"]
fl_tot = fl_n = fin_tot = fin_n = 0
first_by_group = {"early (p, q)": [0, 0], "r-sets": [0, 0]}
for title, who, stem, first, note, _ in SETS:
    f = summ(first) if first else None
    b, star = final_of(stem)
    a = summ("apple-v4-" + stem) or summ("apple-v2-" + stem) or summ("apple-final-" + stem)
    if not b:
        n_any = (f or a or {}).get("n", "?")
        out.append(f"| {title} | {who} | {n_any} | {pct(f)} | n/a | {pct(a)} | | | | {note} |"); continue
    out.append(f"| {title} | {who} | {b['n']} | {pct(f)} | {pct(b)}{star} | {pct(a)} | {b['questionsPerItem']:.2f} | {pct(b, 'unnecessaryAskRate')} | {pct(b, 'silentErrorRate')} | {note} |")
    fin_tot += round(b["finalAccuracy"] * b["n"]); fin_n += b["n"]
    if f:
        fl_tot += round(f["finalAccuracy"] * f["n"]); fl_n += f["n"]
        grp = "r-sets" if stem.startswith("r") and stem[1].isdigit() else ("early (p, q)" if stem[0] in "pq" and stem[1].isdigit() else None)
        if grp:
            first_by_group[grp][0] += round(f["finalAccuracy"] * f["n"]); first_by_group[grp][1] += f["n"]
ap_tot = ap_n = 0
for _, _, stem, _, _, _ in SETS:
    a = summ("apple-v4-" + stem) or summ("apple-v2-" + stem) or summ("apple-final-" + stem)
    if a: ap_tot += round(a["finalAccuracy"] * a["n"]); ap_n += a["n"]
if ap_n: out += ["", f"On-device model alone, pooled over the {ap_n} rows it was run on: {ap_tot/ap_n*100:.1f}% ({ap_tot}/{ap_n})."]
out += ["", f"Pooled over all {fin_n} rows: final {fin_tot/fin_n*100:.1f}% ({fin_tot}/{fin_n})."]
if fl_n:
    out.append(f"Pooled over the {fl_n} rows that have a first look: first look {fl_tot/fl_n*100:.1f}% ({fl_tot}/{fl_n}).")
for k, (a, n) in first_by_group.items():
    if n: out.append(f"First looks, {k}: {a/n*100:.1f}% ({a}/{n}).")
open(os.path.join(HERE, "..", "GENERALIZATION.md"), "w").write("\n".join(out) + "\n")
print("wrote GENERALIZATION.md")
