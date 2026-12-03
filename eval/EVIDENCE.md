# Evidence index (facts only; the poster and blog text are yours)

Each row: the claim, the number, where it comes from, and what it does not show. All numbers are from files in this repo; regenerate with the named script.

| claim | number | source | does not show |
|---|---|---|---|
| The code around the model is most of the accuracy | model only 69.6%, full system 93.4%, 354 vs 21 discordant rows, p = 3.5e-79 | `RIGOR.md` (`tools/rigor_analysis.py`), `figures/fig12_rigor` | 22 sets written by assistants, not users |
| Expert model alone is no better than the cascade | 93.2% vs 93.4%, p = 0.76, 17x cost per item | `RIGOR.md` | one run per arm |
| Stable across repeats | 93.4, 92.8, 93.4 (sd 0.27); pass^3 91.6% | `RIGOR.md`; repeat 2 first hit budget errors, re-run (`README.md`) | same day, same model version |
| Ask policy trade-off | never ask 86.8% (136 silent errors); default 93.4% (25); ask about everything 89.7% (77 unneeded questions) | `OVERNIGHT.md`, `figures/fig13_ask_policy` | one run per policy, differences under about a point are noise |
| Component ablations | rows lost with one rule off (full system 1,319): spoken numbers 68, bare-hour ask rule 26, slang 19, typo repair 9 | `ablation_results.txt`, `figures/fig11_components` | replay of saved model outputs |
| Corrections memory | 18/40 to 37/40 (user A), 13/40 to 33/40 (B), 14/40 to 25/40 (C) | `OVERNIGHT.md`, `README.md` memory sections, `figures/fig3_memory_learning` | simulated users written by me |
| Habit suggestions (length, reminders) | 208 of 220 suggestions tapped (95%); edits 243 to 35 | `HABITS.md`, `figures/fig14_habits` | simulated users, clean habits, perfect judge of suggestions |
| Usual time of day | on 99 habit sentences with no time: 92 shown, 92 right, 0 wrong; edits 394 to 221 | `HABITS_TIME.md`, `README.md` "Fixing known weaknesses" | simulated; a first run that dropped these rows was discarded |
| Habit rule demotion | edits 46 to 38 (plain suggest: 35) | `HABITS.md` | simulated |
| Blind recurrence | repeat rule 80% on set s5 (72 to 83% on s2 to s4) | `README.md` recurrence sections | titles 61.7%, exact 26.7% |
| Style set in the user's voice (synthetic) | 38/60 first look, 83.3% ignoring length; 39/60 after fixes (+1 is within noise) | `README.md` "Style-matched synthetic set"; runs `style-first-look`, `style-after-fixes` | one labeler; read before fixing, so not blind afterwards |
| Prompt injection | 20/24 on the first set; fresh blind set 36/40 with the guard off, 35/40 on | `README.md` "Injection guard" | the guard was a negative result; left off |
| Typical-length table rejected | 83% of 668 earlier length labels are 60; the most common length for every event type is 60 | `README.md` "Fixing known weaknesses" | n/a |
| Live accuracy and offline fallback | 93.6% pooled live; on-device alone 75.4% | `README.md`, `GENERALIZATION.md`, `figures/fig10_offline_fallback` | assistants wrote the sets |
| Animation smoothness | late frames, category switch 84% to 3% (Debug build) | `README.md` "Animation smoothness" | Mac only, not the iPhone |
| Calendar write and read-back | self-tests pass for iCloud and local Google | `README.md` "Calendar sync" | Google server arrival not observed |
| Sealed test on real entries | 21 unseen rows: dates and times 21/21, fully right 19/21 (95% CI 71-97%); both misses are category | `README.md` "SEALED TEST", `runs/*SEALED-TEST*`, labels in `dataset/real_items_labeled.xlsx` (commit 7a311fa) | only 21 rows; labels written by Claude and confirmed on 5 questions; Due tuned on the other 39 |
| Same 78 sentences in other tools | Due 71/78 (91.0%), ChatGPT 72/78 (92.3%, 3 identical runs), Todoist 51/78 (65.4%), Google quick-create 6/78 (7.7%); fully right 83.3 / 82.1 / 64.1 / 6.4% | `competitor/results_2026-12-02/SCORES.md` | Due tuned on 39 of the 78; one run per tool; ChatGPT cost, latency and model unknown; Google's score re-checked by hand on 3 sentences |
| Time to enter an item | modeled median 17.8 s by hand in the Google Calendar form vs 12.7 s with Due (faster on 69 of 78 sentences) | `competitor/klm_manual.py` on `competitor/gold_2026-12-02.csv` | a keystroke-level estimate with typical per-step times, not a stopwatch measurement; excludes page load, typos and the hotkey press |
| Serving profile | cache 93.3% of prompt tokens, 1.04 calls per entry, 3.2% escalate, p50 0.63 s / p99 4.05 s, $0.00008 per entry (216 recent rows); full-sweep p50 0.56 s / p95 1.32 s | computed from `runs/*duenow*`, `*SEALED-TEST*`, `*tune2*` `results.jsonl`; `RIGOR.md` | the 216 rows are not a full sweep; the p95 cause (retries and escalations) is inferred, not isolated |
| Where cost and latency go | 97.8% of entries are one call (p50 0.54 s, p95 0.60 s); the 2.2% that escalate are 38% of spend and 43% of the slowest 5%; output tokens are 73% of a call's cost; latency = 0.39 s + 1.7 ms per output token (r = 0.22) | `README.md` "Dec 3"; latest `runs/*_final-*` | weak fit; p95 varies by day (1.32 s in another run); one proxy |
| Prompt layout and prefix cache | date line last: 96.4% cached, $0.000029 per entry; date first: 1.3% cached, $0.000094 (3.2x); random id first: 0%, $0.000098 | `runs/*cacheexp2-A-stable`, `*cacheexp3-B-datefirst`, `*cacheexp-nonce-C` (77 sentences each) | one set, one run per arm; latency differences within noise; two invalid earlier runs deleted |
| Parse while typing | wait after Enter 0.72 s to 0.03 s for a 1.5 s pause, 1.00 to 1.97 calls per entry | `runs/prefetch-sim-dec2/prefetch_sim.csv` | simulated typing with assumed pauses; real pauses not yet collected |
| Proposal claims scored | 90%+ and 5+ over plain prompt: partly; under 10 s: not measured; ask under 25% and within 3 points of always-ask: partly (always-ask not run); improves with use: simulated only | blog section 6, `proposal.pdf` | n/a |
| Fixes from real use (Dec 2) | "in 1 min" rounding and echoed lead time; own notifications; title guard; typo and range fixes; end of day = 11:59 PM; replay 1,319/1,398 (1,320 before) | `README.md` Dec 2 sections, commits 3c7b07a, 5c53974, 558da67 | the live app behavior on the phone was not re-verified after the last build |

**Not yet measured (needs the user):** a stopwatch-timed baseline against Todoist and by-hand entry (only a keystroke-level estimate exists), the four-week study with real users, and the latest build on the iPhone. A real labeled set now exists (60 entries, 21 sealed) but is small.

Hardware and software versions: `ENVIRONMENT.md`. Raw per-row results for every run: `runs/*/results.jsonl`.
