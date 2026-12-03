# Environment and how to reproduce

Facts only. Everything measured in `eval/README.md` was produced with the versions below.

## Hardware and software
| | |
|---|---|
| Machine | Apple M2 Pro, 32 GB, built-in 3456 x 2234 display at 120 Hz |
| OS | macOS 26.6 (build 25G5057c) |
| Xcode / Swift | Xcode 26.4 (17E192), Apple Swift 6.3, language mode Swift 5 |
| Targets | macOS 14+, iOS 17+ (`Due/project.yml`, generated with XcodeGen 2.49.0) |
| Python | 3.13.5, standard library only for `eval/figures.py` and the analysis scripts |
| On-device model | Apple Foundation Models (macOS 26 / iOS 26, Apple Intelligence), `--model apple` |
| Cloud models | course proxy `https://api.cs2680.com/v1`: `standard` (default), `expert` (fallback); prices per million tokens in `Sources/DueCore/LLMClient.swift` (standard $0.08 in / $0.28 out, expert $2 in / $10 out, as listed by the proxy) |
| Sampling | temperature 0 everywhere except the self-consistency experiment (0.8) |
| Fixed clock | label sets assume "now" is 2026-11-29 10:42, America/New_York (`--now`, `--tz` in `due-eval`) |

## Reproduce
```bash
cd Due
swift test                                  # 220 unit, oracle and fuzz tests, about 3 minutes, no network
swift build

# Free, no API: re-score saved model outputs through the current code
cd ..                                       # repository root
eval/tools/replay_all.sh mylabel            # pooled schedule-field accuracy of the 22 sets
eval/tools/ablate_all.sh                    # one component off at a time (writes the table in eval/ablation_results.txt when redirected)

# Live (course API; budget and rate limit apply: at most 50 requests a minute, set by RequestGate)
source ~/.cs2680_env                        # CS2680_API_KEY
eval/tools/live_all.sh Due/.build/debug/due-eval final score              # all sets, standard with expert fallback
MODEL_FLAGS="--direct --model standard" eval/tools/live_all.sh Due/.build/debug/due-eval direct score    # model-only arm
MODEL_FLAGS="--model expert --fallback expert" eval/tools/live_all.sh Due/.build/debug/due-eval expertonly score

# Tables and figures from the saved runs
python3 eval/tools/write_generalization.py  # eval/GENERALIZATION.md
python3 eval/tools/rigor_analysis.py        # repeats, paired comparisons, cost and latency (eval/RIGOR.md)
python3 eval/figures.py && eval/render_png.sh   # older figure set
python3 eval/tools/blog_figures.py          # the four blog figures (numbers copied from the files named below)
python3 eval/competitor/klm_manual.py       # by-hand vs Due time estimate (section 4.7 of the blog)
```
Raw measurements: `eval/runs/<timestamp>_<label>/results.jsonl` (one row per input: model fields, predicted and expected entry, per-field correctness, latency, tokens, cost) and `summary.json`. Label sets: `dataset/*.csv`. Every figure is generated from those files by `eval/figures.py`; no number is typed by hand.

## Interface benchmark
`DUE_DATA_DIR=<folder in the app sandbox> Due-macOS --sample --no-calendar --bench-animations` writes frame-time statistics to the sandbox temp folder (`due-bench.txt`); see `eval/README.md`, "Animation smoothness".

## Calendar checks
`Due-macOS --selftest-calendar` and `--selftest-google` write temporary entries, read them back and remove them. Run through `open -a` so macOS can show its Calendar prompt.

## Not reproducible by a reader
The course API key and budget; the on-device model needs Apple Intelligence; the calendar checks need your own Calendar accounts.

## Where each blog figure comes from
| figure | numbers | raw data | how to regenerate the numbers |
|---|---|---|---|
| 1. accuracy vs cost | 69.6 / 93.4 / 93.2%, $0.00003 / $0.00006 / $0.00095 | `eval/runs/*/results.jsonl` (the `final-`, `direct-` and `expertonly-` runs) | `python3 eval/tools/rigor_analysis.py` writes `eval/RIGOR.md` |
| 2. ask policy | 86.8 / 93.4 / 89.7%, 136 / 25 / 12 silent errors | `eval/runs/*/results.jsonl` (policy runs) | `python3 eval/tools/overnight_summary.py` writes `eval/OVERNIGHT.md` |
| 3. four tools | 91.0 / 92.3 / 65.4 / 7.7% | `eval/competitor/results_2026-12-02/*.json` | scores in `eval/competitor/results_2026-12-02/SCORES.md` (`eval/tools/score_competitor.py`) |
| 4. prompt layout | 96.4 / 1.3 / 0.0% cached, $0.000029 / $0.000094 / $0.000098 | `eval/runs/*cacheexp2-A-stable`, `*cacheexp3-B-datefirst`, `*cacheexp-nonce-C` | sum `cachedTokens` / `promptTokens` and mean `costUSD` over each run's `results.jsonl` |
Checked in a fresh clone on Dec 2: the replay gives 1,319 / 1,398, `rigor_analysis.py` and `overnight_summary.py` reproduce `RIGOR.md` and `OVERNIGHT.md` unchanged, and the figure-4 numbers recompute from the three run folders. Axes are labelled with units in each SVG, and the figures use bar lightness plus direct value labels so they read in grayscale.
