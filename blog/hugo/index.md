---
title: "Let the model copy, let code compute: optimizing a one-sentence calendar agent"
date: 2026-12-08
authors: ["Holden Schermer"]
summary: "Due turns one typed sentence into a calendar entry and asks only when it is unsure. A deterministic layer around a small model raises accuracy from 69.6% to 93.4%, and routing to the cheap model first matches an expert model at 1/17 of the cost."
tags: ["agents", "routing", "evaluation", "cost", "latency"]
draft: true   # TODO(Holden): set to false after the TODO(Holden) items below are resolved
# cover: "cover.webp"   # TODO(Holden): optional screenshot of the app (landscape, WebP)
toc: true
---

I type "call mom at 7" and a calendar has to decide something a person decides without noticing: 7 in the morning or 7 at night? A to-do app that guesses wrong is worse than no app, because it puts a confident wrong entry in front of me. Due is the app I built for the product track of this course. It turns one typed sentence into a timed event, a date-only deadline or an undated note, writes the dated ones to Google Calendar, asks one short question only when the sentence is unclear, and learns from my corrections.

My main goal was to see how much accuracy I could get from a small, cheap model by changing what surrounds it. On 1,398 labeled sentences, the code around the model raised accuracy from 69.6% to 93.4%. Running the cheap model first and calling the expert model only when needed matched the expert model's accuracy at 1/17 of its cost. A frontier chat model given the same output fields tied Due on parsing, so the case for Due is the system around the model and not a smarter model. The rest of this post covers how I measured that and where the evidence is thin.

<!--more-->

## 1. The problem and the gap

Students keep tasks in a plain list because putting one on a calendar takes a form: date, time, length, repeat, reminder. Existing tools either parse one clean sentence and guess silently, or hand the form back.

The hard part is not reading a date. It is deciding what the text is and what is missing. "A3 due 11:59pm" is a point in time. "Dentist at 2" needs a length. "Reading period Dec 3 to 9" is a span. "Groceries" has no date. "Call mom at 7" has two readings.

My proposal's testable gap was that the best existing quick-entry tool gets ambiguous items wrong without asking, and does not improve with use. I ran the closest tools I use on 78 of my own sentences. Todoist's quick add is the only one that came close: it got kind, date and time right on 65.4% of them. Google Calendar's own quick-create box got 7.7%. Neither asked a question on any sentence. For example, given "cs2680 midterm 12/14 at 9am in the science center. remind me 1 day before", Google made an all-day event for the day I typed it with the whole sentence as the title, and Todoist set the due date to yesterday and dropped the reminder. I also gave the same sentences to a frontier chat model, as the course asks for a plain-model baseline. Section 4.6 explains what that comparison does and does not show.

## 2. Design

The model in Due has a narrow job. It reads the sentence and copies out the words about the date and time into a strict JSON schema, for example `"date_phrase": "fri"` and `"time_phrase": "3pm"`. It never computes a date. A deterministic layer written in Swift, with no model calls, takes those words, a fixed "now" and a time zone, and does the calendar arithmetic. The same layer decides when to ask: a bare hour like "at 7", a weekday that could mean this one or next, "end of day" jargon, or a time that has already passed.

Around that core:

- Two model tiers. The course API sells models at different prices. The "standard" tier is a reasoning model that accepts text and images, with a 262k context and a price of about $0.08 per million input tokens. The "expert" tier is a text-only chat model with a 1M context at about $2 per million, roughly 25 times higher. The API only lists the aliases, so the model families are what each model says about itself: standard calls itself a Qwen model and expert calls itself DeepSeek V3. I did not verify that. Due runs the standard model first and calls the expert model only if the standard model's output is unusable (invalid JSON, or the deterministic layer disagrees with it). That happens on about 2 to 3% of entries. A third, cheaper "starter" tier was unusable on my first test set (section 4.2).
- Memory. Corrections and habits become rules and one-tap suggestions. They are offered and never applied silently. A rule appears after three repeats and is dropped after two overrides.
- Offline fallback. An on-device model is used if the cloud is unreachable. It is 75% accurate alone.
- Calendar. EventKit writes to Google Calendar, with reminders, repeats and delete sync. Due also schedules its own notifications for every reminder.

![The app on iPhone: on the left, "call mom at 7" is ambiguous, so Due asks AM or PM; on the right, a fully specified sentence is saved with the title, category, date, time and reminder it understood, plus Undo.](fig_app_ask.png)
![Saved confirmation after typing "cs2680 midterm 12/14 at 9am in the science center. remind me 1 day before".](fig_app_saved.png)

*Figure 0. The two outcomes of a capture. Sample data in the list behind each card.*

I split the job this way for three reasons. Language models are inconsistent at "next Tuesday", which depends on today's date and on what "next" means, and code is not. Code can be tested exhaustively: the resolver has a 15,000-case calendar oracle and about 200 unit tests, all offline. And a rule in code can be audited and changed without re-prompting anything.

## 3. Evaluation method

I fixed the workloads before the main comparisons.

| workload | rows | who wrote it | note |
|---|---|---|---|
| 22 labeled sets | 1,398 | assistants, in many voices | the code was tuned on the first sets; later sets were written by separate subagents that never saw the code |
| my real entries | 60 | me | I labeled what I wanted before any output; 39 were tuned on or already seen, 21 were sealed and run once |
| cross-tool set | 78 | 18 of my real entries and 60 in my style | typed into each tool's quick entry |

For baselines I used three things. The first is the strongest existing tools on my sentences, Todoist quick add and the Google Calendar quick-create box. The second is a plain frontier model: the same model with no code around it (the "direct" arm), and a frontier chat model given Due's output fields. The third is the by-hand workflow in the Google Calendar event form. I did not time this one with a stopwatch. Section 4.7 explains how I estimated it and what that does and does not support.

An entry counts as right if kind, category, date, time, length and reminders all match the label. I also report "schedule right" (kind, date and time only), questions per entry, silent errors (wrong with no question), cost per entry, and latency at p50 and p95.

Runs were live against the course API from one user, sequentially or two requests at a time at 40 to 60 requests per minute, since the proxy asks for fewer than 100. Latency numbers are for that load only. I ran three repeats of the full system, used exact McNemar tests for paired comparisons and Wilson 95% intervals. I switched off one component at a time by replaying saved model outputs, so the ablation cost no API calls. Raw per-row results for every run are in `eval/runs/`.

## 4. Results

### 4.1 The deterministic layer is most of the accuracy

![Accuracy against cost per entry for three arms](fig1-accuracy-vs-cost.svg)
*Figure 1. Same 1,398 sentences, same day. The model alone is cheapest and worst. Due and the expert-plus-layer arm are equally accurate but 17 times apart in cost.*

| arm | accuracy | cost per entry | latency p50 / p95 |
|---|---|---|---|
| model alone, no deterministic layer | 69.6% | $0.00003 | 0.51 s / 0.63 s |
| Due: standard model + layer, expert as fallback | 93.4% | $0.00006 | 0.56 s / 1.32 s |
| expert model + the same layer | 93.2% | $0.00095 | 0.59 s / 1.24 s |

Adding the layer took accuracy from 69.6% to 93.4%. It fixed 354 sentences and broke 21 (exact McNemar, p ≈ 3.5e-79). Three repeats of the full system gave 93.4%, 92.8% and 93.4% (standard deviation 0.27 points), and 91.6% of sentences were right in all three.

Switching off one rule at a time, with the full system at 1,321 rows right, showed where the layer earns its keep. Spoken numbers like "quarter past eight" cost 72 rows when removed, the ask rule for a bare hour cost 28, slang like "tmrw" and "tn" cost 27, and typo repair on date words cost 15.

### 4.2 A bigger model is not worth it here

The expert model scored 93.2% against Due's 93.4%. That difference is too small to detect (p = 0.76), which does not prove they are equal but does mean there is no accuracy to buy at 17 times the cost. On my first 77-sentence set the cheapest tier was unusable (10.4%, with garbled titles and wrong kinds), and the middle tier matched the expert at about 1/37 of its price. So Due runs the middle model and escalates about 3% of the time.

### 4.3 Where the time and the money go

The course notes on cost-effective agents say to trace the baseline, find the expensive path, keep reusable instructions in a stable prefix, and report latency bought separately from cost saved. I went through each in turn.

In the full sweep of 1,478 entries, 97.8% were one standard-model call (p50 0.54 s, p95 0.60 s). The 2.2% that escalated made two calls (p50 1.09 s), accounted for 38% of all spend and were 43% of the slowest 5% of entries. After escalating, 23 of those 32 entries were right. The rest of the tail looks like provider noise, since the slowest single call took 14 s. The tail also depends on the day: repeat 1 of the 22-set comparison had a p95 of 1.32 s and the later sweep had 0.60 s.

For the cost ledger, I used the proxy's prices of $0.08 per million uncached input tokens, $0.004 cached and $0.28 output. An average entry sends 76 uncached input tokens and 835 cached ones and receives 91 output tokens, for $0.000035. Output is 73% of that, uncached input 17% and cached input 10%. With no caching the same call would cost $0.000098, which is 2.8 times more.

Prompt layout turned out to be a 3× lever. Due keeps the instructions, schema and examples first and the date line last, so every request shares one long prefix. I tested this instead of assuming it, using 77 sentences, each "typed" one minute after the last, under three layouts.

![Prompt layout, prefix cache hits and cost per entry](fig4-prompt-layout-cache.svg)
*Figure 4. The same 77 sentences under three layouts. A date line at the start changes the prefix every minute and defeats the cache. A random id is the negative control.*

With the date last, 96.4% of prompt tokens were cached and an entry cost $0.000029. With the date first, 1.3% were cached and it cost $0.000094, which is 3.2 times more. The random-id control, which no cache can hit, cost $0.000098. Accuracy did not move (74, 76 and 73 of 77, which is noise). Median latency was 0.63, 0.72 and 0.88 s, a small effect, and the means (1.04 and 0.74 s) disagree because of one slow call in the first arm. I therefore claim a cost effect but not a latency effect. A direct probe of the provider agrees: a prompt whose first line changed every minute got 0 of 1,166 tokens cached on all five calls, while a stable prefix reused 1,088 of 1,140. I first mis-ran the date-first arm because my shell did not pass the option, so it silently repeated the default. Every row's token count matched the default's exactly, which gave it away, and I discarded those runs.

For latency, I regressed it on output tokens across the sweep and got about 0.39 s fixed plus 1.7 ms per output token, although the fit is weak (r = 0.22). At 91 tokens, decoding explains roughly 28% of the mean, so shrinking the JSON by 30 tokens would save only about 0.05 s. I did not do it. The fixed part is network, queueing and prefill on a hosted API I cannot change, so the one lever left was to hide it.

A parse only reads. Nothing reaches the list or the calendar until I press Enter, so Due can start the model call in the background once the text has sat still for 0.8 s. On Enter it uses the result only if the final text is exactly the text that was parsed, and otherwise it parses normally. Sentences measured from the moment of the parse ("in 5 min", "now") are skipped, and a sentence gets at most three speculative calls. I measured this against the live API with simulated typing on 30 sentences. The pauses are my assumption and not data about a person.

| typing before Enter | wait after Enter, median / p95 | calls per entry |
|---|---|---|
| no speculation | 0.72 s / 1.00 s | 1.00 |
| pause 0.5 s (shorter than the 0.8 s trigger, so nothing started) | 0.81 s / 1.19 s | 1.00 |
| pause 1.5 s | 0.03 s / 0.17 s, 100% used | 1.00 |
| pause 3 s | 0.00 s / 0.00 s, 97% used | 1.03 |
| paused mid-sentence first, then pause 1.5 s | 0.00 s / 0.52 s, 100% used | 1.97 |

This buys latency with calls, and the course notes say to report the two separately. If I stop mid-sentence it costs about one wasted call per entry, at roughly $0.00003 each, and if I type straight through it costs nothing extra. I do not know how often my real pauses are long enough. The app logs this on the device (Settings, Usage so far). **TODO(Holden): after a few days of use, paste the real "parsed while typing was used" count and the median wait after Enter.**

### 4.4 Asking is part of the system

![Accuracy and errors under three ask policies](fig2-ask-policy.svg)
*Figure 2. One run per policy on the same 1,398 sentences. Differences under about a point are noise.*

Never asking is fast and quietly wrong 136 times. Asking more cuts silent errors to 12, but interrupts me 77 times for nothing and buys no accuracy on these labels. Due asks on about 10.7% of entries, with 25 silent errors and 10 needless questions. I looked for a better ask signal than my hand-written rules and did not find one. The model's own "ambiguous" flag was set on only 2 of the 26 silent errors, and flagging every row where repeated runs disagreed would have asked on 29% of entries. My proposal expected a usable per-field confidence from the model. That is the main thing that changed, and section 6 covers it.

### 4.5 It learns from corrections (simulated users only)

With simulated users, held-out exact match went from 18 to 37 of 40, 13 to 33, and 14 to 25 once the corrections log was on. Of 220 habit suggestions, 208 were accepted and edits fell from 243 to 35. These users are simulated. I did not run the proposal's four weeks of daily use with friends, so the claim that edits fall by a third over weeks is not tested on a person.

### 4.6 On my own entries, and against other tools

On the 21 sealed real entries, all 21 dates and times were right and 19 of 21 were fully right (95% interval 71% to 97%, so about ±12 points). Both misses were category calls (Recruiting vs Personal), and one was on a label I wrote myself. I ran the sealed set once, after the last change, and changed nothing afterward.

![Four tools on the same 78 sentences](fig3-four-tools.svg)
*Figure 3. The same 78 sentences into each tool. Solid bars: kind, date and time right. Dashed bars: also category, reminders and length.*

| | kind, date, time right | fully right |
|---|---|---|
| Due | 71/78 (91.0%) | 65/78 (83.3%) |
| Plain frontier prompt (ChatGPT, 3 runs, identical) | 72/78 (92.3%) | 64/78 (82.1%) |
| Todoist quick add | 51/78 (65.4%) | 50/78 (64.1%) |
| Google Calendar quick-create box | 6/78 (7.7%) | 5/78 (6.4%) |

There are three things to read carefully here. First, the frontier prompt ties Due on parsing, which my proposal's risk section predicted for clean sentences. A plain prompt with Due's output fields gets the same scores. Thus Due's edge over a frontier model is the rest of the system: asking, memory, the calendar, notifications, and a cascade 17 times cheaper than the expert model. I did not measure the chat model's cost or latency, so I cannot put numbers on that. Second, I tuned Due on 39 of these entries and did not tune the other tools, so this compares the products as they are and is not Due on unseen data. Third, Google's quick-create box recognizes some "today at 3pm" phrases and almost nothing else. I re-checked three sentences by hand in my own Google Calendar to confirm the low score is Google's behavior and not a mistake in how I entered them.

### 4.7 Time to enter an item

My proposal promised a timed by-hand baseline, and I did not run it with a stopwatch. Instead I estimated both sides with per-step times for typing, pointing, clicking and thinking (the keystroke-level model), summed over each of the 78 sentences' real steps. I used 0.28 s per keystroke for an average typist, 1.10 s to point, 0.20 s per click, 0.40 s to move hands between keyboard and mouse and 1.35 s for a mental step. For Due the steps are thinking, typing the whole sentence, pressing Enter and waiting for the parse (0.56 s, my measured p50), plus reading a question and tapping an answer when Due asks. By hand they are opening the event form, typing the title, setting the date, setting the time or All day, adding a reminder when the sentence has one, and saving.

| | median | mean |
|---|---|---|
| Google Calendar event form, by hand | 17.8 s | 18.6 s |
| Due | 12.7 s | 13.8 s |

Due was faster on 69 of 78 sentences. Typing the sentence is most of Due's time, so the gap comes from not filling in fields. This is a model and not a measurement. Real people will differ from the constants I used, and neither side includes page or app load time, typos or reading the confirmation. Due's number also leaves out the hotkey press, about half a second. The script is `eval/competitor/klm_manual.py`, so anyone can rerun or change the constants. A stopwatch run on real entries would replace this.

### 4.8 What real use found that no test set had

Using the app daily found four bugs, and I fixed each for a class of inputs and not one sentence.

- "Remind me in 1 min" never fired. The resolver kept only hours and minutes, so "in 1 min" was rounded down, and by the time the model call and calendar save finished, that minute had passed. The model also sometimes read it as "1 minute before", which put the alert in the past. I fixed it by rounding up and ignoring a lead time the sentence does not state.
- Reminders written to Google Calendar did not alert my phone. Calendar alarms are not reliably delivered, so Due now schedules its own notification for every reminder.
- A title got shortened to one word. On some runs the model summarized a long sentence. A guard now falls back to my own words when the title keeps under half of them.
- Typos like "tuesdsay" and "toady", and times without a colon like "745-9pm", broke repeats and dates. A small typo corrector and a range fix cover them. The offline replay of all 22 sets stayed at 1,319 of 1,398 (1,320 before). The one row that changed is an old label that assumed "end of the day" means 5 PM.

### 4.9 What did not work

A prompt-injection guard scored 36/40 with it off and 35/40 on, so I left it off. A "typical length" table for events cannot help because 83% of labels are 60 minutes. Escalating to the expert whenever model and code disagree gave the same accuracy at 37 times the cost. A "coming Monday" rule broke 7 sentences, so I reverted it. Asking on every uncertain sentence caused 77 needless questions with no accuracy gain.

## 5. Limitations and threats to validity

Each of these limits what the results can support, so I say why next to each one.

- **Most of my test sentences were written by AI assistants and not collected from people.** This is the biggest limit. Assistants write cleaner and more regular sentences than people type in a hurry, and they have habits of their own, so a model parsing them may find them easier than real student text. I also tuned the deterministic layer on the first sets, which means 93.4% is partly the layer fitted to that style. On sets written by assistants that never saw the code, my first looks were 87%, 63% and 94%. I treat that range as the realistic expectation for unfamiliar phrasing. A dataset collected from real students would be stronger evidence, and I did not have time to collect one.
- **Only 21 real entries were unseen.** With so few, one miss moves the score by almost 5 points, and the 95% interval is 71% to 97%. So 21/21 dates and times right is encouraging but is not strong evidence of a particular accuracy. An assistant wrote the labels before any run and I confirmed them on five questions and not row by row, so a labeling mistake could be hiding in there. In the 78-sentence comparison with other tools, I had tuned Due on 39 entries and had not tuned the other tools, so that table compares the products as they are and is not Due on unseen data.
- **The by-hand comparison is an estimate.** I did not time myself entering items by hand. The numbers come from a keystroke-level model with typical per-step times (section 4.7). They show the expected size of the gap, but a real person's typing speed and familiarity with Google Calendar could move it in either direction, and the model leaves out page load time and typos.
- **The learning results and the parse-while-typing results are simulated.** The learning results use simulated users and the speculation results use simulated typing pauses. They show that the mechanisms work, but not that real people correct the way I simulated or pause long enough for speculation to help. Real pauses come from the app's timing log, which I have only just started collecting.
- **One day, one model version and one run per policy.** I repeated only the full system. Without repeats, differences under about a point between policies are noise. Latency also depends on the day: the same system had a p95 of 1.32 s in one run and 0.60 s in another, and I did not control the proxy's load. The latency numbers should not be assumed to hold on another day.
- **The comparison with ChatGPT is not controlled.** It used a chat interface with a short instruction and not a fixed API call. I know neither its cost nor which model served it, so I cannot compare its cost or latency with Due's.
- **Smaller gaps.** Google Calendar sync is verified on the device, but I did not observe entries arriving on Google's servers. I also could not verify how Todoist's quick add works internally, so I describe its results and not its method.

## 6. Goals reached, and what changed since the proposal

My proposal set four claims. Here is how each came out.

| proposal claim | result |
|---|---|
| 90%+ on a held-out set of 100 real items, above Todoist and 5+ points above a plain prompt | Partly. 93.4% on 1,398 assistant-written sentences; plain prompt (same model) 69.6%; Todoist 65.4%. The real held-out set is 21 items, not 100. |
| Under 10 s from hotkey to saved entry, against 30 to 60 s by hand | Not met in the estimate. Modeled median is 12.7 s for Due and 17.8 s by hand, and typing is most of Due's time. The model call itself is 0.56 s. Not timed with a stopwatch. |
| Ask on under 25% of items, within 3 points of always-asking | Partly. Due asks on 10.7%. "Always ask" was not run, and asking more was 3.7 points worse. |
| Improves with use (edits down by a third; held-out correctness higher with the corrections log) | Simulated only. No real weeks of use. |

Against my three goal levels, I reached most of the 75% goal. Capture to a structured entry to Google Calendar works daily for me, the ask policy was compared against never-ask, and the Todoist and plain-prompt baselines ran. I did not freeze a 100-item set or run a stopwatch baseline. I reached parts of the 100% goal (the ablation grid and an ask-policy comparison) but not the live study with friends, the weekly improvement curve or the timing study. Of the 125% stretch goals, I built bulk paste, the small-model-first cascade with a cost and accuracy comparison, and work-block placement, and I did not measure the work-block feature. I also built safe speculation (parse while typing), which the proposal did not list, and measured it in simulation.

Several things changed. The model does not return a per-field confidence. Its own ambiguity flag was nearly useless as an ask signal (2 of 26 silent errors), so asking moved into code rules, and the model now copies words while the deterministic layer does the date math. The store is a local JSON file and not SQLite, and the calendar writer uses EventKit and not the Google Calendar API, which avoided an OAuth setup. The longitudinal study became simulated users.

## 7. Links

- Repository: https://github.com/HoldenSch/due. The evidence index is `eval/EVIDENCE.md`, and run instructions are in `README.md` and `Due/README.md`.
- Public demo: none. A two-minute live demo runs on a Mac or iPhone with the course API key.
- Poster: `poster/poster.pdf` in the repository.

## 8. How I used AI

AI coded the app and helped me make the poster. This post began as a Claude Code draft built from my results, and I edited it. I chose the project, the claim and the baselines, wrote my 60 real entries and ran Todoist and Google Calendar by hand.

AI misled me once in a way that mattered. Test sets written by AI and then tuned against made my accuracy look higher than it was. I caught it when separate AI-written sets that had not seen the code scored 87%, 63% and 94%.

What it cost: **TODO(Holden): your Claude Code usage and the course API spend.** The course API budget for this project was $1.00 in total.

The Claude Code session logs are in the repository under `ai-logs/`: https://github.com/HoldenSch/due/tree/main/ai-logs. I trimmed them to fit GitHub: long tool outputs are cut, images are removed, and keys and email addresses are redacted.
