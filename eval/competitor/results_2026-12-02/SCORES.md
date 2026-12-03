# Competitor scores, entered 2026-12-02 (facts only)

Source: `DueTest_all_tools.json` (78 sentences x 5 sources). Scored by `eval/tools/score_competitor.py` against `competitor/key.csv`, key re-derived for 2026-12-02. Due = `runs/2026-12-02T165750Z_duenow-2026-12-02` (standard + expert fallback, `--now 2026-12-02T12:00`).

| tool | schedule right | fully right | asked | unnecessary questions |
|---|---|---|---|---|
| Todoist | 51/78 (65.4%) | 50/78 (64.1%) | 0 | 0 |
| Google Calendar | 6/78 (7.7%) | 5/78 (6.4%) | 0 | 0 |
| ChatGPT run 1 | 72/78 (92.3%) | 64/78 (82.1%) | 9 | 4 |
| ChatGPT run 2 | 72/78 (92.3%) | 64/78 (82.1%) | 10 | 5 |
| ChatGPT run 3 | 72/78 (92.3%) | 64/78 (82.1%) | 10 | 5 |
| **Due (same day)** | 71/78 (91.0%) | 65/78 (83.3%) | 11 | 5 |

Caveats recorded with the data:
- Google Calendar: in 65 of 78 rows the whole sentence stayed as the event title, all-day, dated today (13 rows were parsed). RE-CHECKED by hand on 2026-12-02 in Holden's Google Calendar (web), using the `q` quick-create box ("Add title and time"): sentence 1 (`cs2680 midterm 12/14 at 9am ...`) saved as an all-day event dated Dec 2 with the full sentence as title; sentence 22 (`dentist appt 12/11 at 10am`) did not parse its date or time (the box still offered "Add time" and the date stayed Dec 2); sentence 6 (`go to the gym today at 3pm`) parsed: title "go to the gym", Dec 2, 3-4pm. All three match the agent's rows exactly, so the 7.7% is a genuine result for Google's quick-create box (it recognizes some relative phrases with a clock time, not dates like 12/14, tmrw or reminders), not an agent mistake. Test calendar "DueTest" and its test events were deleted afterwards.
- Todoist: 41 of 78 rows show no reminders (reminders need a paid plan); sentence 18's `entered_at` was missing and was filled from sentence 17 (01:17).
- ChatGPT was given Due's own parsing instruction (same fields, three categories, today's date), so it is a prompted model with Due's schema, not the ChatGPT app's own to-do behaviour.
- Todoist/ChatGPT were entered ~01:15-01:26 on Dec 2, Google Calendar ~11:29-11:35 on Dec 2, Due run as of 12:00 Dec 2.
- On this 78-sentence set ChatGPT (82.1% fully right, 3 runs identical) is level with Due (83.3%); the sets differ in which rows they miss.
