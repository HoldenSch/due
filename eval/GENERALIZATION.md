# Generalization results (generated)

Rendered by `python3 tools/write_generalization.py` from `eval/runs/*/summary.json`. Do not edit by hand.

`first look` is the first run of the code on that set (the code as it stood when the set arrived). `final` is the shipped code on the same set after fixing the classes of phrasing the misses showed, so it is optimistic wherever the set was looked at.
`on-device only` is Apple's on-device model alone (the offline fallback), same code and scoring. Every set was written by Claude or a Claude subagent; none is human-labeled. Rows are scored on kind, date, time, duration, reminders and whether the question was needed (category too, unless marked).

| set | author | n | first look | final | on-device only | q/item | unnecessary asks | silent errors | note |
|---|---|---|---|---|---|---|---|---|---|
| dev (tuned) | Claude | 77 | n/a | 96.1% | 70.1% | 0.17 | 0.0% | 0.0% |  |
| hard (tuned) | Claude | 37 | n/a | 97.3% | 75.7% | 0.14 | 0.0% | 0.0% |  |
| holdout | Claude (dev author) | 60 | 98.3% | 98.3% | 76.7% | 0.15 | 0.0% | 0.0% |  |
| holdout2: phone-typing student | subagent | 70 | 87.1% | 94.3% | 70.0% | 0.11 | 0.0% | 0.0% |  |
| holdout3: formal, wordy | subagent | 70 | 62.9% | 92.9% | 68.6% | 0.10 | 0.0% | 0.0% |  |
| holdout4: pasted emails, syllabi, Slack | subagent | 70 | 94.3% | 98.6% | 84.3% | 0.11 | 1.6% | 0.0% |  |
| for Holden (114 rows) | Claude, at Holden's request | 114 | 84.2% | 93.9% | 72.8% | 0.11 | 1.0% | 0.9% |  |
| p5: voice dictation | subagent | 60 | 38.3% | 96.7% | 73.3% | 0.12 | 0.0% | 1.7% |  |
| p6: nurse and parent | subagent | 60 | 83.3% | 98.3% | 88.3% | 0.15 | 1.9% | 0.0% | category ignored |
| p7: day-first (UK, India, Australia) | subagent | 60 | 61.7% | 88.3% | 75.0% | 0.08 | 3.8% | 5.0% | day-first order |
| p8: software engineer | subagent | 60 | 81.7% | 90.0% | 81.7% | 0.12 | 3.8% | 1.7% | category ignored |
| p9: telegraphic notes | subagent | 60 | 88.3% | 93.3% | 71.7% | 0.07 | 0.0% | 5.0% |  |
| q1: voice assistant, 2nd author | subagent | 60 | 80.0% | 98.3% | 78.3% | 0.10 | 0.0% | 1.7% |  |
| q2: day-first, 2nd author | subagent | 60 | 75.0% | 91.7% | 58.3% | 0.12 | 3.8% | 3.3% | day-first order |
| q3: teacher and coach | subagent | 60 | 96.7% | 98.3% | 81.7% | 0.10 | 0.0% | 1.7% | category ignored |
| q4: calendar invites and notices | subagent | 60 | 88.3% | 90.0% | 85.0% | 0.08 | 1.9% | 1.7% | category ignored |
| q5: non-native phrasing and typos | subagent | 60 | 48.3% | 90.0% | 61.7% | 0.08 | 2.0% | 3.3% |  |
| r1: retiree | subagent | 60 | 86.7% | 91.7% | 78.3% | 0.10 | 0.0% | 1.7% | category ignored; first look is on code that had seen no r-set |
| r2: freelancer | subagent | 60 | 86.7% | 91.7% | 83.3% | 0.12 | 1.9% | 1.7% | category ignored; as r1 |
| r3: high-school student | subagent | 60 | 81.7% | 80.0% | 66.7% | 0.13 | 5.8% | 3.3% | as r1 |
| r4: travel itineraries | subagent | 60 | 76.7% | 90.0% | 73.3% | 0.13 | 4.0% | 5.0% | category ignored; as r1 |
| r5: keyboard and autocorrect damage | subagent | 60 | 63.3% | 98.3% | 88.3% | 0.13 | 0.0% | 0.0% | as r1 |

On-device model alone, pooled over the 1398 rows it was run on: 75.4% (1054/1398).

Pooled over all 1398 rows: final 93.6% (1308/1398).
Pooled over the 1284 rows that have a first look: first look 78.5% (1008/1284).
First looks, early (p, q): 74.2% (445/600).
First looks, r-sets: 79.0% (237/300).
