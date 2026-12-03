# Due labeled set: spec for authoring

Goal: about 120 short task inputs with the answer YOU intend, written before you see any model output.
This set is the evaluation. Every number on the poster comes from it, so the labels must be yours, not mine and not a model's.

## Rules
1. Write the input first, then the gold fields, without running any model. Do not look at `probe/` results while labeling.
2. Inputs are one line, the way you would type them. Include typos, abbreviations, and lowercase. Do not clean them up.
3. Every item has a fixed `now`: use `2026-11-29T10:42` (Sunday, America/New_York) unless the item says otherwise.
   Write inputs as if typed that morning ("tmrw" is Monday Nov 30).
4. Five inputs are burned (I already saw the outputs). Do not reuse these: "coffee w/ priya fri 3pm", "finish blog draft by dec 8", "keep in mind: try the ramen place near campus", "interview with acme next tues 2pm for 45 min", "cs2680 assignment 3 due 11:59pm".
5. Do not copy anyone else's data without asking them. Use your own tasks. Remove names if a friend is mentioned.

## Fields (CSV columns in `labels_template.csv`)
| column | meaning |
|---|---|
| `input` | the text exactly as typed |
| `stratum` | one of the strata below |
| `kind` | `timed` (has a clock time), `date_only` (a date, no time), `ongoing` (no date, stays visible) |
| `category` | `CS2680`, `Recruiting`, or `Personal`. If a reasonable person could pick two, put both with `/` and `cat_ambiguous=1` |
| `date` | the intended date, `YYYY-MM-DD`, empty for ongoing |
| `time` | `HH:MM` 24h, empty if none |
| `duration_min` | intended length in minutes for events, empty if not an event |
| `reminders_min` | acceptable reminder offsets in minutes before, space separated; write `default` if any sensible default is fine |
| `should_ask` | `1` if a good assistant should ask a question before saving, else `0` |
| `ask_reason` | if `should_ask=1`: what is missing or ambiguous (for example `no date`, `next tues ambiguous`) |
| `answer_if_asked` | what you would reply, so the item can still be scored after the question (for example `Tuesday Dec 8`) |

Scoring rule (fixed now, so it cannot be tuned later): an item is **correct** if the saved entry matches `kind`, `category`, `date`, `time` and (for events) `duration_min`, and the reminders fall inside `reminders_min`. If `should_ask=1`, asking is correct and the final entry after your `answer_if_asked` must match. If `should_ask=0`, asking is an unnecessary question (counted separately), not a failure. Saving a wrong guess when `should_ask=1` is a silent error.

## Strata and quotas (total 120)
| stratum | n | example idea |
|---|---|---|
| `explicit` | 10 | "dentist dec 12 3:30pm" |
| `weekday` | 12 | "office hours thu 4pm" |
| `relative_day` | 12 | "call mom tonight", "submit form in 2 wks" |
| `ambiguous_phrase` | 14 | "next fri", "this weekend", "eod", "end of month" (mostly `should_ask=1`) |
| `date_only` | 14 | "pset due friday", "rent due the 1st" |
| `missing_date` | 8 | "problem set due 11:59pm" (`should_ask=1`) |
| `ongoing` | 12 | "remember to ask prof about letter", "ideas for blog" |
| `messy` | 8 | typos, slang, abbreviations: "mtg w/ prof thurs aftn" |
| `explicit_reminder` | 10 | "pay rent on the 1st, remind me 3 days before" |
| `category_tricky` | 8 | "coffee chat with alex" (Recruiting or Personal) |
| `real_life` | 12 | real items from your own notes or calendar over the past month |

Aim for variety inside each stratum: different phrasings, not the same sentence with a new noun. I will group near-duplicates into the same split.

## What happens next (me)
1. When you send the CSV, I assign dev (60) and test (60) by phrasing template, and freeze `now` and the scoring script.
2. I tune prompts and rules on dev only. Test is run once per configuration.
3. I report every configuration tried, including the ones that lost.

At 60 test items a 95% interval on accuracy is roughly plus or minus 10 to 12 points, so the poster will lead with cost, latency, question rate and failure cases rather than small accuracy gaps.
