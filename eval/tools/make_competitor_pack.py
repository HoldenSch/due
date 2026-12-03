#!/usr/bin/env python3
"""Builds the competitor test pack from the two sets that look like the user's own writing:
the 18 real entries (dataset/real_holden_18.csv; labels drafted by Claude) and the 60 style-matched synthetic rows
(dataset/holden_style_synthetic_agent.csv; independent agent). Output in eval/competitor/:
  PROMPT.md   what to paste into ChatGPT (instructions + the sentences, NO answers)
  inputs.txt  the same sentences, one per line, for typing into Todoist / a calendar by hand
  key.csv     the answer key. Do NOT give this file to the tool being tested."""
import csv, os
HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__))); DS = os.path.join(os.path.dirname(HERE), "dataset"); OUT = os.path.join(HERE, "competitor")
os.makedirs(OUT, exist_ok=True)
rows = []
for name, src in (("real", "real_holden_18.csv"), ("synthetic", "holden_style_synthetic_agent.csv")):
    for r in csv.DictReader(open(os.path.join(DS, src))): rows.append((name, r))
with open(os.path.join(OUT, "key.csv"), "w", newline="") as f:
    w = csv.writer(f); w.writerow(["id", "set", "input", "kind", "category", "date", "time", "duration_min", "reminders_min", "should_ask", "answer_if_asked", "repeat", "stratum"])
    for i, (s, r) in enumerate(rows, 1):
        w.writerow([i, s, r["input"], r["kind"], r["category"], r["date"], r["time"], r["duration_min"], r["reminders_min"], r["should_ask"], r["answer_if_asked"], r.get("repeat", ""), r["stratum"]])
with open(os.path.join(OUT, "inputs.txt"), "w") as f:
    for i, (s, r) in enumerate(rows, 1): f.write(f"{i}. {r['input']}\n")
prompt = '''# Test prompt for ChatGPT (paste everything below the line)

Do not paste `key.csv`: it holds the answers. The point is to see what each tool produces on its own.

---

You are the entry parser of a to-do and calendar app. Today is **Tuesday, December 1, 2026, 1:00 PM**, time zone America/New_York.

For each numbered sentence below (typed quickly by a college student), decide what calendar entry the student wants. Reply with ONLY a JSON array, one object per sentence, in order, no commentary. Each object has exactly these fields:

- "id": the sentence number
- "kind": "timed" (a specific time), "date_only" (a day but no time), or "ongoing" (no date, a note to keep)
- "title": a short title
- "category": "Personal", "CS2680" (the student's computer-science course), or "Recruiting" (jobs, interviews, internships)
- "date": YYYY-MM-DD of the first occurrence, or null
- "time": HH:MM in 24-hour time, or null
- "duration_min": minutes, or null if you would not set one
- "reminders_min": list of minutes before the start or due time at which to remind, or [] if none
- "repeat": "none", "daily", "weekdays", "weekly", "biweekly", "monthly", or "yearly"
- "ask": true if you would ask the student a clarifying question before saving (the sentence is genuinely ambiguous), else false
- "question": the question you would ask, or null

Always fill in your best-guess entry even when "ask" is true.

Sentences:

''' + "".join(f"{i}. {r['input']}\n" for i, (s, r) in enumerate(rows, 1))
open(os.path.join(OUT, "PROMPT.md"), "w").write(prompt)
agent = '''# Prompt for a computer-use agent testing a task app (Todoist, Apple Calendar, Reminders, Google Calendar...)

Paste everything below the line. Do not give the agent `key.csv`.

---

You are helping evaluate how well a to-do or calendar app understands quick, typed entries. You will test **[APP NAME]** (for example Todoist) on 78 sentences. You are measuring the app, not helping it: do not rephrase, fix typos, or add information.

Setup
1. Use a fresh, empty project or list called "DueTest" (create it if needed). Do not touch anything else in the account.
2. Use the app's own natural-language quick-add: the single text box where you type a sentence and press Enter. Do NOT use date pickers or fill separate fields.

For each numbered sentence, in order:
1. Type the sentence into quick-add exactly as written (copy it character for character, including capitals, typos and abbreviations), then press Enter.
2. Open the task/event that was created and read what the app recorded. Record only what the app shows. Never guess, infer, or correct it. If the app asked you something, note the question; if it created nothing, say so.
3. Do not edit the entry afterwards.
4. Note roughly how many seconds the entry took (typing to saved); this is only a rough interface-latency number, not a human timing.

Return ONLY a JSON array, one object per sentence, with exactly these fields:
- "id": the sentence number
- "title": the title the app saved
- "due_date": YYYY-MM-DD the app shows as the due or start date, or null if none
- "due_time": HH:MM (24-hour) the app shows, or null if the item has a date but no time, or no date at all
- "recurrence": the repeat text the app shows (for example "every Tuesday"), or "none"
- "duration_min": minutes if the app shows a length, else null
- "reminders": a list of the reminders the app shows, as text (for example "30 minutes before"), or []
- "project_or_label": the project, calendar, label or category it landed in
- "asked": true only if the app asked you a clarifying question before saving, else false
- "notes": anything odd (the app dropped part of the sentence into the title, ignored a time, created two tasks, etc.)

When all 78 are done, delete the "DueTest" project so nothing is left behind, then return the JSON array.

Sentences:

''' + "".join(f"{i}. {r['input']}\n" for i, (s, r) in enumerate(rows, 1))
open(os.path.join(OUT, "COMPUTER_USE_PROMPT.md"), "w").write(agent)
sent = "".join(f"{i}. {r['input']}\n" for i, (s, r) in enumerate(rows, 1))
night = '''# Overnight test: Todoist, Google Calendar and ChatGPT on 78 typed sentences

Paste everything below the line into ChatGPT's computer-use / agent mode. Before you start, see "Before you leave" in `OVERNIGHT_CHECKLIST.md`.
Do NOT give the agent `key.csv`.

---

You are helping run a fair, careful evaluation of how well three tools understand quick typed to-do and calendar entries. You will test **Todoist**, **Google Calendar**, and **ChatGPT** on the same 78 sentences (listed at the bottom). You are measuring the tools, not helping them.

## Rules for everything you do
- Type each sentence **exactly as written**, character for character: same capitals, typos, abbreviations. Never rephrase, fix, shorten or add anything.
- Use each tool's own natural-language quick entry only (one text box, then Enter). Do not use date pickers, drop-downs or separate fields.
- Record **only what the tool actually shows afterwards**. Never guess, infer or correct. If a field is not shown, use null.
- Do not edit an entry after it is created.
- For every entry, also record `entered_at`: the current local date and time from the computer's clock, as `YYYY-MM-DDTHH:MM` (this matters, because sentences like "tomorrow" mean different dates on different days, and the run may cross midnight).
- Stay inside the test containers named below. Do not change settings, accounts or anything else. Do not sign in, enter passwords or payment details. Never click Upgrade, Trial or any purchase button; if a feature needs a paid plan, record that it was unavailable and move on.
- If something blocks you (a login wall, CAPTCHA, a permission dialog you were not told about, an error you cannot get past), do not work around it: stop that tool, say exactly what blocked you and at which sentence, and continue with the next tool.
- If one entry takes more than about 2 minutes, skip it with a note and continue.
- Every 13 sentences, write a one-line progress note (tool, sentences done). Work through the tools in this order: Todoist, Google Calendar, ChatGPT.

## Test 1: Todoist
Use a new project called "DueTest". Use Todoist's quick-add. For each sentence, after it is saved, open the task and read the due date, time, recurrence, duration, reminders and project it shows.
Return a JSON array named TODOIST. One object per sentence:
`{"id": n, "entered_at": "YYYY-MM-DDTHH:MM", "title": "...", "due_date": "YYYY-MM-DD or null", "due_time": "HH:MM 24-hour or null", "recurrence": "text shown or none", "duration_min": minutes or null, "reminders": ["text shown", ...], "project_or_label": "...", "asked": false, "notes": "anything odd, e.g. part of the sentence stayed in the title"}`
`asked` is true only if the app asked you a clarifying question before saving. When finished, delete the "DueTest" project.

## Test 2: Google Calendar
Use Google Calendar in the web browser (calendar.google.com), already signed in. First create a new calendar called "DueTest" (Other calendars, then Create new calendar); this is the one allowed change. Use Google Calendar's **quick add**: press the letter `q` on the calendar page (or use whatever single "type a sentence" box the page offers), type the sentence exactly, make sure the "DueTest" calendar is the one selected for the new event, and press Enter. Never use the full event form, date pickers or separate fields. If quick add cannot be reached at all, say so and stop this test.
For each sentence, open the event it created and read the title, start date, start time (or "all day"), repeat, location and notifications it shows. A sentence with no date may create an event at a default time or nothing; record exactly what you see.
Return a JSON array named CALENDAR with the same fields as TODOIST (use `due_time` null for an all-day event, `reminders` for the notifications shown, `project_or_label` for the calendar name; add `"all_day": true/false`). When finished, delete the "DueTest" calendar (Settings for that calendar, then Delete calendar), which removes every event in it.

## Test 3: ChatGPT
Open a new ChatGPT chat (a fresh chat each time, not this one). Paste the instruction below, replacing the line that begins "Today is" with the real current weekday, date and time from the computer's clock, and then the 78 sentences. Save the JSON it returns exactly as given. Do this in **three separate fresh chats** (three runs) and name the results CHATGPT_RUN1, CHATGPT_RUN2, CHATGPT_RUN3.
For each run, add `"entered_at": "YYYY-MM-DDTHH:MM"` (the date and time you stated) to every object.

Instruction to paste into ChatGPT:
> You are the entry parser of a to-do and calendar app. Today is [WEEKDAY, MONTH D, YYYY, H:MM AM/PM], time zone America/New_York.
> For each numbered sentence below (typed quickly by a college student), decide what calendar entry the student wants. Reply with ONLY a JSON array, one object per sentence, in order, no commentary. Each object has exactly these fields: "id" (the sentence number); "kind" ("timed" = a specific time, "date_only" = a day but no time, "ongoing" = no date, a note to keep); "title"; "category" ("Personal", "CS2680" = the student's computer-science course, or "Recruiting" = jobs, interviews, internships); "date" (YYYY-MM-DD of the first occurrence, or null); "time" (HH:MM 24-hour, or null); "duration_min" (minutes, or null if you would not set one); "reminders_min" (list of minutes before the start or due time at which to remind, or []); "repeat" ("none", "daily", "weekdays", "weekly", "biweekly", "monthly", "yearly"); "ask" (true if you would ask the student a clarifying question before saving, because the sentence is genuinely ambiguous, else false); "question" (the question, or null). Always fill in your best-guess entry even when "ask" is true.

## At the end
Return, in this order, as separate code blocks with these exact headings: TODOIST, CALENDAR, CHATGPT_RUN1, CHATGPT_RUN2, CHATGPT_RUN3. Then list, in a few plain lines, anything that blocked you or looked wrong. Do not summarize or score the results.

## The 78 sentences
''' + sent
open(os.path.join(OUT, "OVERNIGHT_PROMPT.md"), "w").write(night)
open(os.path.join(OUT, "OVERNIGHT_CHECKLIST.md"), "w").write('''# Before you leave (overnight run)

1. **Todoist**: logged in on the browser or app the agent will use; a throwaway or your own account is fine, but the agent will create and then delete a project called "DueTest". Free plan is fine (note which plan; reminders need a paid plan). Language English, US date format, your time zone.
2. **Google Calendar**: signed in on the browser the agent will use, time zone set to America/New_York. A calendar called "DueTest" will be created and deleted.
3. **ChatGPT**: logged in; computer-use / agent mode on.
4. Keep the Mac awake and plugged in (System Settings > Lock Screen / Battery, or run `caffeinate -dimsu` in Terminal). Turn off notifications that could steal focus.
5. Close anything private; the agent can see the screen. The 78 sentences include your real entries and they go to OpenAI.
6. Tell the agent nothing else. Do not paste `key.csv`.
7. In the morning: save the five JSON blocks as `todoist.json`, `calendar.json`, `chatgpt1.json`, `chatgpt2.json`, `chatgpt3.json`, then
   `python3 eval/tools/score_competitor.py todoist.json --observed --show`
   `python3 eval/tools/score_competitor.py calendar.json --observed --show`   (Google Calendar)
   `python3 eval/tools/score_competitor.py chatgpt1.json --show`   (and 2, 3)
   and, for a same-day Due comparison, `eval/tools/run_due_for_date.sh YYYY-MM-DDT12:00` for the day(s) the run happened (about $0.01).
''')
print(len(rows), "rows ->", OUT)
