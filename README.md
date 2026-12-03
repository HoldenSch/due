# Due

A native macOS and iOS app that turns one typed sentence into a calendar entry, a date-only deadline, or an ongoing note, and asks one question only when the sentence is ambiguous. Built for CS2680 (agent systems), product track.

```
Due/        SwiftUI app (macOS 14+, iOS 17+), Swift package DueCore, CLIs due-parse and due-eval, unit tests
dataset/    labeled-set spec and template, model-written test sets, split.py (dev/test split for your own labels)
eval/       evaluation notes with every measured number and caveat, per-run results, poster figures (figures.py)
probe/      early probes of the course proxy and Apple's on-device model
reports/    model-choice research notes
HANDOFF.md  checklist of what remains
```

## How the agent works
The model only copies the date and time words out of the sentence (strict JSON schema); Swift code resolves them against a fixed "now" and time zone. Ambiguity is decided by rules in code (next weekday, bare hour, weekend, end of day, past time, missing date), not by the model's confidence. Invalid output, an unreadable phrase, a whole-sentence date phrase, or the model and the code disagreeing about whether there is a date escalates once to a stronger model. Corrections you make are stored and fed back into later prompts, and can become reusable rules. Dated items are written to a "Due" calendar through EventKit.

## Run it
Open `Due/Due.xcodeproj`, choose `Due-macOS` or `Due-iOS`, press Run, and paste the course API key in Settings (kept in the Keychain). Details and launch flags: `Due/README.md`.

```bash
cd Due
source ~/.cs2680_env                      # exports the course API key
swift test                                # about 200 tests incl. a 15,000-case calendar oracle, no network (one speed test can exceed its 20 s limit on a loaded machine)
swift run due-parse --now 2026-11-29T10:42 "coffee w/ priya fri 3pm"
swift run due-eval --gold ../dataset/dev_claude.csv --label my-run --model standard --fallback expert
```

## Reproduce the main results
Hardware, software versions and the fixed clock are in `eval/ENVIRONMENT.md`. Every number in the poster and blog is listed with its source file in `eval/EVIDENCE.md`.

| result | command (from the repository root) | needs API |
|---|---|---|
| tests, calendar oracle | `cd Due && swift test` | no |
| all 22 sets re-scored on saved model outputs (1,319/1,398), per-component ablation | `eval/tools/replay_all.sh <label>`, `eval/tools/ablate_all.sh` | no |
| repeats, model-only and expert-only arms, McNemar (`eval/RIGOR.md`) | `python3 eval/tools/rigor_analysis.py` (reads `eval/runs/`); live runs: `eval/tools/final_runs.sh` | live runs only |
| ask-policy frontier (`eval/OVERNIGHT.md`) | `python3 eval/tools/overnight_summary.py` | no |
| 60 real entries: labels, tune and sealed test | `python3 eval/tools/import_real_items.py dataset/real_items_labeled.xlsx` (labels frozen in commit 7a311fa; sealed runs in `eval/runs/*SEALED-TEST*`) | scoring only |
| Todoist, Google Calendar and ChatGPT on 78 sentences | `python3 eval/tools/score_competitor.py eval/competitor/results_2026-12-02/<tool>.json [--observed]`; Due the same day: `eval/tools/run_due_for_date.sh 2026-12-02T12:00` | Due run only |
| time to enter an item, by hand vs Due (a keystroke-level estimate, not a stopwatch measurement) | `python3 eval/competitor/klm_manual.py` (reads `eval/competitor/gold_2026-12-02.csv`) | no |
| figures | poster charts are inline SVG in `poster/poster.html` (numbers from the files above); blog figures: `python3 eval/tools/blog_figures.py`; the older figure set: `python3 eval/figures.py` | no |

Raw per-row results behind every figure: `eval/runs/*/results.jsonl` (live and replay runs), `eval/competitor/results_2026-12-02/` (tool outputs and `SCORES.md`).

## Evaluation status
See `eval/README.md`. Short version: accuracy on test sets written by the developer's assistant is high (about 97 to 100%) because the code was tuned against them; first runs on sets written by three other assistants in different voices scored 87%, 63% and 94%. No human-labeled set has been scored yet.
