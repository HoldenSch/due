# Due

Native macOS and iOS app. Type a task in plain English; Due turns it into a timed event, a deadline with a date but no time, or an ongoing note, writes dated items to a "Due" calendar through EventKit, asks one question only when something is ambiguous, and remembers your corrections.

## Layout
- `Sources/DueCore/` shared logic (Swift package): `DateResolver` (dates resolved in code, not by the model), `Parser` (model call, ask/accept rules), `LLMClient`, `Memory` (corrections and rules), `Store`, `EventKitCalendar`.
- `Sources/due-parse/` terminal tool that runs the same pipeline.
- `Tests/DueCoreTests/` date resolver tests.
- `App/` SwiftUI app for both platforms. `project.yml` generates `Due.xcodeproj` (`xcodegen generate`).

## Using it
- Type a sentence in the dark bar and press Return. Due saves it, or asks one question first.
- Several tasks at once: separate them with new lines or semicolons, or use the plus menu then "Add several at once". Due saves what is clear and asks about the rest one at a time. "Undo all" removes the batch.
- Mac: `Control-Option-Space` from any app brings Due forward with the field focused. `Cmd-N` new task, `Cmd-Shift-N` add several, `Cmd-,` settings, `Cmd-[` and `Cmd-]` change week, `Cmd-0` this week, `Esc` dismisses a question.
- Repeating items: "gym every tuesday 6pm", "office hours tue/thu 4pm", "daily standup 9:30", "rent monthly", "haircut every 3 weeks", "book club first monday of the month", "dad's birthday every oct 21", "every tuesday until dec 15". Repeats are detected in code, written to Calendar as a real recurrence rule, and drawn on every matching day of the week grid. "The weekly report is due friday" is a one-off, not a repeat.
- Not sure of the answer? **Skip, save a guess** saves the item anyway: a missing time becomes an all-day item, a missing day becomes a pinned note, an ambiguous day or AM/PM takes the first choice. Guessed items say so in the list until you open and save them. Cancel (✕ or Esc) drops the item and leaves your sentence in the field.
- Right-click (Mac) or long-press (iPhone) any item for Done, Edit, Move to, Delete. Delete shows a short Undo. Confirmation cards fade after 8 seconds.
- When Due asks a question, the answer box is focused: type a reply and press Return, or press Return on an empty box to take the first suggestion. On the Mac, ⌘1, ⌘2 ... pick a suggestion.
- Change what you already have by typing: "move dentist to friday 11am", "push gym back a day", "mark pset done", "cancel the interview". It needs a matching item; short single-line input only, so pasted text can never move or delete anything. Each has Undo.
- More edits by sentence: "make dentist 30 min", "remind me 2 hours before the interview", "no reminders for gym", "rename dentist to dr kim cleaning", "move gym to recruiting", "skip gym this week" (one occurrence of a repeating item; also in the item's menu). When several items match, you pick one from a short list. Length, reminder and category edits count as corrections, so Due offers to remember them as rules.
- Typing something you already have shows "You already have this" with the existing item, and asks before adding a copy.
- First launch shows a short welcome with examples and the two setup steps.
- Two tasks in one sentence become two items: "buy milk and call mom tomorrow 3pm". A day or time at the end is shared.
- Events that overlap in time sit side by side in the week and day grid (up to three columns; a crowded hour shows "+N more" with the titles on hover; a day with more than three all-day items shows "+N more" too). A new event that overlaps another shows "Overlaps ..." on the confirmation. Deadlines have "Plan time for this" in the editor: it finds free weekday working hours before the due date and adds a work block.
- Also read from the sentence: place ("at Blue Bottle", "in room 204", "on zoom"), people ("w/ priya"), travel ("20 min walk", adds a "time to leave" reminder), a time zone ("3pm PT" is converted to your zone and kept on the calendar entry), spans ("sat 9am to sun 9am", "dec 3-5"), and repeats like "1st and 15th", "last day of every month". "Twice a week" or "3x a day" stays a pinned habit with its frequency.
- Ticking an item off moves it to a quiet "Completed" line under the lists (tap to open, "Clear completed…" to delete them), with a short Undo. Completed items stay out of the lists and the counts.
- Habits: after you type or change the same length or reminders for similar items three times, the confirmation card suggests it on the next one ("Usually 45 min for gym"). It is only a suggestion: tap to apply or "Not for this". After three taps Due offers to make it a rule. Settings, Your habits, shows what it has learned and lets you forget it or turn it off.
- Tap an item to edit it. Changing a reminder or length records a correction and offers to save a reusable rule.

## Run
Open `Due.xcodeproj`, pick `Due-macOS` or `Due-iOS`, press Run. A free Apple ID is enough for the Mac and the simulator; a physical iPhone needs a team set under Signing and expires after 7 days.
In Settings, Calendar, choose which account gets the entries: iCloud and other accounts get a "Due" calendar; Google does not allow other apps to add calendars, so choosing it files entries in your main Google calendar. A line under the setting says where entries go and whether they leave this Mac.
In Settings paste the course API key (stored in the Keychain). Base URL is `https://api.cs2680.com/v1`; models are `standard` (default) and `expert` (fallback).

Categories are managed from the main screen: the + beside the category pills adds one (name, what belongs in it, color, and whether it is the catch-all), and a long-press or right-click on a pill edits or deletes it. Settings has a toggle for guessing AM or PM on common hours, one for settling AM or PM from the sentence's context, and shows what Due has learned (rules, "end of day" time).

Launch flags for development: `--no-calendar` (skip EventKit), `--no-notifications`, `--no-keychain` (do not read the API key, so a rebuilt app never waits on a Keychain prompt), `--sample` (seed a week of items), `--sample-stress` (a crowded week: same-time events, overlap chains, ten in one hour, long titles, seven all-day items),
`--snapshot [--dark]` (Mac: render the live window to a PNG in the sandbox temp folder and quit), `--selftest-calendar` and
`--selftest-notifications` (create, read back and delete real entries; write the result to the sandbox temp folder), `--selftest-parse "text"` (run one sentence through the app's own parser, including the on-device fallback).
Launch the Mac app through `open -a` for the self-tests so macOS can show its permission prompts.

## Terminal
```bash
source ~/.cs2680_env
swift run due-parse --now 2026-11-29T10:42 "coffee w/ priya fri 3pm" "keep in mind: renew passport"
swift test
```

## Data
Items, corrections and a per-parse log (`parses.jsonl`: latency, tokens, cost, asked or not) live in the app's Application Support folder. The log is the raw material for the evaluation.

## Evaluation
```bash
source ~/.cs2680_env
swift run due-eval --gold ../dataset/dev_claude.csv --label my-run --model standard --fallback expert
swift run due-eval --gold ../dataset/memory_stream_claude.csv --memory-stream --label memory
```
Flags: `--ignore-category` (score date, time, kind, duration, reminders and asking only), `--day-first` (3/12 is 3 December), `--ask-bare` (always ask AM or PM), `--direct` (model-only ablation), `--categories "Name:description;..."` (use your own category list; the last is the catch-all), `--memory-stream`, `--replay <run dir>` with `--schedule-only` (re-score the code around the model on saved model outputs, no API).
`due-eval` scores each row per `../dataset/SPEC.md` and writes `results.jsonl` and `summary.json` under `../eval/runs/`. Results and caveats: `../eval/README.md`.

## Not built yet
A category-aware cloud fallback for the on-device model, a default length by event type (measured and rejected: see `../eval/README.md`), and an injection guard that helps (one is built and off by default). Nothing has been scored against a set labeled by the user yet; the template and importer are `../dataset/real_items_template.xlsx` and `../eval/tools/import_real_items.py`.
