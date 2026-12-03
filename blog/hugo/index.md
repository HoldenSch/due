---
title: "Let the model copy, let code compute: optimizing a one-sentence calendar agent"
date: 2026-12-08
authors: ["Holden Schermer"]
summary: "Due turns one typed sentence into a calendar entry and asks only when unsure. The code around a small model adds 23.8 points over the model alone, and a cheap-model cascade matches an expert model at 1/17 the cost. A frontier chat model given the same output fields ties it on parsing, so the case for Due is the system around the model."
tags: ["agents", "routing", "evaluation", "cost", "latency"]
draft: true   # TODO(Holden): set to false after the TODO(Holden) items below are resolved
# cover: "cover.webp"   # TODO(Holden): optional screenshot of the app (landscape, WebP)
toc: true
---

I type "call mom at 7" and a calendar has to decide something a person decides without noticing: 7 in the morning or 7 at night? A to-do app that guesses wrong has done worse than nothing, because it puts a confident wrong entry in front of me. **Due** is the app I built for this course's product track. It turns one typed sentence into a timed event, a date-only deadline or an undated note, writes the dated ones to Google Calendar, asks one short question only when the sentence is genuinely unclear, and learns from my corrections.

The headline result: on 1,398 labeled sentences, the code around a small model adds **23.8 points** over that model alone (69.6% to 93.4%), and a cascade that runs the cheap model first matches the expert model's accuracy at **1/17 of its cost**. On 21 real entries I typed and sealed before the final run, every date and time came out right. But a frontier chat model given the same output fields ties Due on parsing, so the case for Due is not that its model is smarter. It is what surrounds the model. The rest of this post says how I know, and where the evidence is thin.

<!--more-->

## 1. The problem and the gap

Students keep tasks in a plain list because getting one onto a calendar takes a form: date, time, length, repeat, reminder. Existing tools either parse one clean sentence and guess silently, or hand the form back.

The hard part is not parsing a date. It is deciding what the text *is* and what is missing. "A3 due 11:59pm" is a point in time. "Dentist at 2" needs a length. "Reading period Dec 3 to 9" is a span. "Groceries" has no date. "Call mom at 7" has two readings.

**The testable gap (from my proposal):** on real student task text, the best existing quick-entry tool gets ambiguous items wrong without asking, and does not improve with use. I ran the closest tools I use on my own sentences. Todoist's quick add and the Google Calendar quick-create box never asked a question on any of 78 sentences (0 of 78 each) and scored 65.4% and 7.7% on kind, date and time (section 4.6). I also gave the same sentences to a frontier chat model, as the course asks for a plain-model baseline (section 4.6 explains why it forces an honest caveat).

## 2. Design

The model in Due has a narrow job. It reads the sentence and *copies out the words* about the date and time into a strict JSON schema: `"date_phrase": "fri"`, `"time_phrase": "3pm"`. It never computes a date. A Swift **date resolver** takes those words, a fixed "now" and a time zone, and does the calendar arithmetic. A second layer of code, not the model, decides **when to ask**: a bare hour like "at 7", a weekday that could mean this one or next, "end of day" jargon, a time that has passed.

Around that core:

- **Cascade of two models.** The course API sells model *tiers* at different prices. The **"standard" tier** is a small, fast, cheap model (about $0.08 per million input tokens); the **"expert" tier** is a larger model priced about 25 times higher per token. Due runs the standard model first and calls the expert model only if the standard model's output is unusable (invalid JSON, or the code's own check disagrees with it). That happens on about 2 to 3% of entries. Elsewhere in this post, "cheap model" means the standard tier and "expert" means the expert tier. A third, cheaper "starter" tier was unusable on my first test set (section 4.2).
- **Memory.** Corrections and habits become rules and one-tap suggestions. They are offered, never applied silently: a rule after three repeats, dropped after two overrides.
- **Offline fallback.** An on-device model if the cloud is unreachable (75% accurate alone).
- **Calendar.** EventKit writes to Google Calendar, with reminders, repeats and delete sync. Due also schedules its own notifications for every reminder.

![The app on iPhone: on the left, "call mom at 7" is ambiguous, so Due asks AM or PM; on the right, a fully specified sentence is saved with the title, category, date, time and reminder it understood, plus Undo.](fig_app_ask.png)
![Saved confirmation after typing "cs2680 midterm 12/14 at 9am in the science center. remind me 1 day before".](fig_app_saved.png)

*Figure 0. The two outcomes of a capture. Sample data in the list behind each card.*

I split the job this way for three reasons. Language models are inconsistent at "next Tuesday", which depends on today and on what "next" means; code is not. Code can be tested exhaustively (the resolver has a 15,000-case calendar oracle and about 200 unit tests, all offline). And a rule in code can be audited and changed without re-prompting anything.

## 3. Evaluation method

**Workloads (fixed before the main comparisons):**

| workload | rows | who wrote it | note |
|---|---|---|---|
| 22 labeled sets | 1,398 | assistants, in many voices | the code was tuned on the first sets; later sets were written by separate subagents that never saw the code |
| my real entries | 60 | me | I labeled what I wanted *before* any output; 39 tuned on or already seen, **21 sealed and run once** |
| cross-tool set | 78 | 18 of my real entries + 60 in my style | typed into each tool's quick entry |

**Baselines.** (1) The strongest existing tools on my sentences: Todoist quick add and the Google Calendar quick-create box. (2) A plain frontier model: the same model with no code around it (the "direct" arm), and a frontier chat model given Due's output fields. (3) The by-hand workflow, timed: **TODO(Holden): not done.** My proposal promised a timed by-hand baseline (30 items entered by hand into Google Calendar). I did not run it, so I make no claim that Due is faster to use than typing into a form.

**Metrics.** An entry is right if kind, category, date, time, length and reminders match the label. I also report "schedule right" (kind, date and time only), questions per entry, **silent errors** (wrong with no question), cost per entry, and latency p50 and p95.

**Protocol.** Live runs against the course API, one user, sequentially or two requests at a time at 40–60 requests per minute (the proxy asks for fewer than 100). Latency numbers are for that load only. Three repeats of the full system. Exact McNemar tests for paired comparisons and Wilson 95% intervals. One component switched off at a time by replaying saved model outputs, so the ablation costs no API calls. Raw per-row results for every run are in `eval/runs/`.

## 4. Results

### 4.1 The code is most of the accuracy

![Accuracy against cost per entry for three arms](fig1-accuracy-vs-cost.svg)
*Figure 1. Same 1,398 sentences, same day. The model alone is cheapest and worst; Due and the expert-plus-code arm are equally accurate but 17 times apart in cost.*

| arm | accuracy | cost per entry | latency p50 / p95 |
|---|---|---|---|
| model alone, no code | 69.6% | $0.00003 | 0.51 s / 0.63 s |
| **Due: cheap model + code, expert as fallback** | **93.4%** | **$0.00006** | 0.56 s / 1.32 s |
| expert model + the same code | 93.2% | $0.00095 | 0.59 s / 1.24 s |

Adding the code took accuracy from 69.6% to 93.4%: it fixed 354 sentences and broke 21 (exact McNemar, p ≈ 3.5e-79). Three repeats of the full system gave 93.4, 92.8 and 93.4% (standard deviation 0.27 points), and 91.6% of sentences were right in all three.

### 4.2 A bigger model is not worth it here

The expert model scored 93.2% against Due's 93.4%, a difference too small to detect (p = 0.76; that does not prove they are equal, but there is no accuracy to buy) at 17 times the cost. On my first 77-sentence set the cheapest tier was unusable (10.4%: garbled titles, wrong kinds), and the middle tier matched the expert at about 1/37 of its price. So Due runs the middle model and escalates only about 3% of the time.

### 4.3 One level deeper: where the time and the money go

The course's notes on cost-effective agents say to trace the baseline, find the expensive path, keep reusable instructions in a stable prefix, and report latency bought separately from cost saved. Here is each in turn.

**The expensive path.** In the full sweep (1,478 entries), 97.8% were one cheap-model call (p50 0.54 s, p95 0.60 s). The 2.2% that escalated made two calls (p50 1.09 s), cost **38% of all spend**, and were 43% of the slowest 5% of entries. The rest of the tail is provider noise (the slowest single call was 14 s). After escalating, 23 of those 32 entries were right. The tail also depends on the day: repeat 1 of the 22-set comparison had a p95 of 1.32 s, the later sweep 0.60 s.

**The cost ledger** (cheap-model calls, at the proxy's prices of $0.08 per million uncached input tokens, $0.004 cached, $0.28 output). An average entry sends 76 uncached input tokens, 835 cached ones, and receives 91 output tokens, for $0.000035: **output is 73% of the cost**, uncached input 17%, cached input 10%. With no caching the same call would cost $0.000098, 2.8 times more.

**Prompt layout is a 3× lever.** Due keeps the instructions, schema and examples first and the date line last, so every request shares one long prefix. I tested that instead of assuming it: 77 sentences, each "typed" one minute after the last, under three layouts.

![Prompt layout, prefix cache hits and cost per entry](fig4-prompt-layout-cache.svg)
*Figure 4. The same 77 sentences under three layouts. A date line at the start changes the prefix every minute and defeats the cache; a random id is the negative control.*

With the date last, 96.4% of prompt tokens were cached and an entry cost $0.000029. With the date first, 1.3% were cached and it cost $0.000094, **3.2 times more**. The random-id control, which no cache can hit, cost $0.000098. Accuracy did not move (74, 76 and 73 of 77, which is noise). Median latency was 0.63, 0.72 and 0.88 s, a small effect, and the means (1.04 and 0.74 s) disagree because of one slow call in the first arm, so I claim a cost effect but not a latency effect. A direct probe of the provider agrees: a prompt whose first line changed every minute got 0 of 1,166 tokens cached on all five calls, while a stable prefix reused 1,088 of 1,140. (I first mis-ran the date-first arm because my shell did not pass the option, so it silently repeated the default; every row's token count matched the default's exactly, which gave it away, and I discarded those runs.)

**Latency, one level deeper.** Regressing latency on output tokens across the sweep gives about 0.39 s fixed plus 1.7 ms per output token (the fit is weak, r = 0.22). At 91 tokens, decoding explains roughly 28% of the mean, so shrinking the JSON by 30 tokens would save only about 0.05 s, and I did not do it. The fixed part is network, queueing and prefill on a hosted API that I cannot change. The one lever left is to hide it.

**Safe speculation: parse while typing.** A parse only reads: nothing reaches the list or the calendar until I press Enter. So Due starts the model call in the background once the text has sat still for 0.8 s, and on Enter it uses the result only if the final text is *exactly* the text that was parsed (otherwise it parses normally). Sentences measured from the moment of the parse ("in 5 min", "now") are skipped, and a sentence gets at most three speculative calls. I measured it against the live API with *simulated* typing (30 sentences; the pauses are my assumption, not data about a person):

| typing before Enter | wait after Enter, median / p95 | calls per entry |
|---|---|---|
| no speculation | 0.72 s / 1.00 s | 1.00 |
| pause 0.5 s (shorter than the 0.8 s trigger, so nothing started) | 0.81 s / 1.19 s | 1.00 |
| pause 1.5 s | **0.03 s / 0.17 s**, 100% used | 1.00 |
| pause 3 s | **0.00 s / 0.00 s**, 97% used | 1.03 |
| paused mid-sentence first, then pause 1.5 s | 0.00 s / 0.52 s, 100% used | 1.97 |

This buys latency with calls, and the course notes say to report the two separately: if I stop mid-sentence it is about one wasted call per entry, at roughly $0.00003 each, and if I type straight through it costs nothing extra. What I do not know is how often my real pauses are long enough. The app logs timing on the device (Settings, Usage so far). **TODO(Holden): after a few days of use, paste the real "parsed while typing was used" count and the median wait after Enter.**

### 4.4 Asking is part of the system

![Accuracy and errors under three ask policies](fig2-ask-policy.svg)
*Figure 2. One run per policy on the same 1,398 sentences. Differences under about a point are noise.*

Never asking is fast and quietly wrong 136 times. Asking more cuts silent errors to 12 but interrupts me 77 times for nothing and, on these labels, buys no accuracy. Due asks on about 10.7% of entries. I looked for a better ask signal than my hand-written rules and did not find one: the model's own "ambiguous" flag was set on only 2 of the 26 silent errors, and flagging every row where repeated runs disagreed would ask on 29% of entries. (My proposal expected a usable per-field confidence from the model; that is the main thing that changed, see section 6.)

### 4.5 It learns from corrections (simulated users only)

In simulated users, held-out exact match went from 18 to 37 of 40, 13 to 33, and 14 to 25 once the corrections log was on. Of 220 habit suggestions, 208 were accepted and edits fell from 243 to 35. **These users are simulated.** I did not run the proposal's four weeks of daily use with friends, so the claim that edits fall by a third over weeks is not tested on a person.

### 4.6 On my own entries, and against other tools

On the 21 sealed real entries, **all 21 dates and times were right and 19 of 21 were fully right** (95% interval 71–97%, so about ±12 points). Both misses were category calls (Recruiting vs Personal), one on a label I wrote myself. I ran the sealed set once, after the last change, and changed nothing afterward.

![Four tools on the same 78 sentences](fig3-four-tools.svg)
*Figure 3. The same 78 sentences into each tool. Solid bars: kind, date and time right. Dashed bars: also category, reminders and length.*

| | kind, date, time right | fully right |
|---|---|---|
| **Due** | 71/78 (91.0%) | 65/78 (83.3%) |
| Plain frontier prompt (ChatGPT, 3 runs, identical) | 72/78 (92.3%) | 64/78 (82.1%) |
| Todoist quick add | 51/78 (65.4%) | 50/78 (64.1%) |
| Google Calendar quick-create box | 6/78 (7.7%) | 5/78 (6.4%) |

Three things to read carefully. **The frontier prompt ties Due on parsing**, as my proposal's own risk section predicted for clean sentences. A plain prompt with Due's output fields gets the same scores. So Due's edge over a frontier model is the rest of the system: asking, memory, the calendar, notifications, and a cascade 17 times cheaper than the expert model. I did not measure the chat model's cost or latency, so I cannot put numbers on that. **I tuned Due on 39 of these entries and not the other tools**, so this compares products as they are, not Due on unseen data. And **Google's quick-create box** recognizes some "today at 3pm" phrases and almost nothing else; I re-checked three sentences by hand in my own Google Calendar to confirm the low score is Google's behavior and not a mistake in how I entered them.

### 4.7 What real use found that no test set had

Using the app daily found four bugs, each fixed for a class of inputs, not one sentence:

- **"Remind me in 1 min" never fired.** The resolver kept only hours and minutes, so "in 1 min" was rounded *down*, and by the time the model call and calendar save finished, that minute had passed. The model also sometimes read it as "1 minute before", which put the alert in the past. Fix: round up, and ignore a lead time the sentence does not state.
- **Reminders written to Google Calendar did not alert my phone.** Calendar alarms are not reliably delivered, so Due now schedules its own notification for every reminder.
- **A title shortened to one word.** On some runs the model summarized a long sentence. A guard now falls back to my own words when the title keeps under half of them.
- **"tuesdsay", "toady", "745-9pm".** Typos in day words and times without a colon broke repeats and dates. A small typo corrector and a range fix cover them. The offline replay of all 22 sets stayed at 1,319 of 1,398 (1,320 before; the one row is an old label that assumed "end of the day" means 5 PM).

### 4.8 What did not work

A prompt-injection guard (36/40 right with it off, 35/40 on, so I left it off). A "typical length" table for events (83% of labels are 60 minutes, so it cannot help). Escalating to the expert whenever model and code disagree (same accuracy, 37 times the cost). A "coming Monday" rule (broke 7 sentences, reverted). Asking on every uncertain sentence (77 needless questions, no accuracy gain).

## 5. Limitations and threats to validity

- **Most test sentences were written by assistants and the code was tuned on them.** First looks on sets written by assistants who never saw the code were 87%, 63% and 94%. That spread is the honest range for unfamiliar phrasing; 93.4% is the number after tuning.
- **The unseen real set is 21 entries.** The margin is about ±12 points. Labels were written by an assistant before any run and confirmed by me on five questions, not row by row.
- **No timed comparison with Todoist or by hand.** I cannot say Due is faster to use.
- **One day, one model version, one run per policy.** Repeats were run for the full system only.
- **The "learns from you" results are simulated users.**
- **Google Calendar sync** is verified on the device; I did not observe entries arriving on Google's servers.
- **Latency depends on the day.** The same system had a p95 of 1.32 s in one run and 0.60 s in another; I did not control the proxy's load.
- **The parse-while-typing numbers use simulated typing.** Real pauses come from the app's timing log, which I have only just started collecting.
- **The ChatGPT comparison** is a chat interface with a short instruction, not a controlled API call; I know neither its cost nor which model served it.

## 6. Goals reached, and what changed since the proposal

My proposal set four claims. Scored honestly:

| proposal claim | result |
|---|---|
| 90%+ on a held-out set of 100 real items, above Todoist and 5+ points above a plain prompt | **Partly.** 93.4% on 1,398 assistant-written sentences; plain prompt (same model) 69.6%; Todoist 65.4%. The real held-out set is 21 items, not 100. |
| Under 10 s from hotkey to saved entry, against 30–60 s by hand | **Not measured.** The model call is 0.56 s median; typing and by-hand entry were not timed. |
| Ask on under 25% of items, within 3 points of always-asking | **Partly.** Due asks on 10.7%. "Always ask" was not run; asking more was 3.7 points *worse*. |
| Improves with use (edits down by a third; held-out correctness higher with the corrections log) | **Simulated only.** No real weeks of use. |

Against my three goal levels: I reached most of the **75%** goal (capture to a structured entry to Google Calendar, working daily for me; the ask policy compared against never-ask; the Todoist and plain-prompt baselines run) but not all of it (no frozen 100-item set, no timed manual baseline). I reached parts of the **100%** goal (the ablation grid, an ask-policy comparison) but not the live study with friends, the weekly improvement curve or the timing study. Of the **125%** stretch goals, I built bulk paste, the small-model-first cascade with a cost and accuracy comparison, and work-block placement; I did not measure the work-block feature. I also built safe speculation (parse while typing), which the proposal did not list, and measured it in simulation.

What changed: the interpreter does not return a per-field confidence. The model's own ambiguity flag was nearly useless as an ask signal (2 of 26 silent errors), so asking moved into code rules. The model now copies words and code does the date math. The store is a local JSON file rather than SQLite, and the calendar writer uses EventKit rather than the Google Calendar API (no OAuth setup). The longitudinal study became simulated users.

## 7. Links

- Repository: **TODO(Holden): paste the link to the repo that holds `project/`** (the evidence index is `eval/EVIDENCE.md`; run instructions are in `README.md` and `Due/README.md`).
- Public demo: none. A two-minute live demo runs on a Mac or iPhone with the course API key.
- Poster: `poster/poster.pdf`.

## 8. How I used AI

**TODO(Holden): edit this section so it states only what is true, in your words. The course requires it, and you must be able to explain your work without assistance.** A draft from the record:

- **Delegated:** most of the code, the labeled test sets other than my 60 real entries, the figures, the first draft of this post. Claude Code wrote and ran the evaluation harness, and subagents wrote independent test sets in different voices.
- **What I did myself:** choosing the project and the claim, typing and deciding the intent of my 60 real entries, the decisions about what to keep (for example, dropping the injection guard), running the three tools by hand, and reviewing this post. **TODO(Holden): add what else you did.**
- **Where it helped:** exhaustive tests and a replay harness that let me re-score 1,398 sentences with no API calls; finding bugs by probing odd inputs.
- **Where it misled me, and how I caught it:** (1) Test sets written by an assistant and tuned against inflated accuracy; I caught it by running sets written by separate assistants who never saw the code (87%, 63%, 94% first looks). (2) It first suggested my low Google Calendar score was probably a data-entry mistake; I re-checked three sentences by hand and the score was real. (3) An early habit-learning simulation silently dropped sentences with no time; I caught it by comparing row counts, discarded the run and re-ran it.
- **What it cost:** **TODO(Holden): your Claude Code usage and the course API spend.** The course API quota for this project was $1.00 in total; the evaluation runs cost cents each.
- **The record:** Claude Code session logs. **TODO(Holden): attach the redacted archive as the course requires (the full archive is about 214 MB, over GitHub's 100 MB limit).**
