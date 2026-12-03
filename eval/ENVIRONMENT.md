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
cd project/Due
swift test                                  # 153 unit, oracle and fuzz tests, about 3 minutes, no network
swift build

# Free, no API: re-score saved model outputs through the current code
cd ..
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
python3 eval/figures.py && eval/render_png.sh
```
Raw measurements: `eval/runs/<timestamp>_<label>/results.jsonl` (one row per input: model fields, predicted and expected entry, per-field correctness, latency, tokens, cost) and `summary.json`. Label sets: `dataset/*.csv`. Every figure is generated from those files by `eval/figures.py`; no number is typed by hand.

## Interface benchmark
`DUE_DATA_DIR=<folder in the app sandbox> Due-macOS --sample --no-calendar --bench-animations` writes frame-time statistics to the sandbox temp folder (`due-bench.txt`); see `eval/README.md`, "Animation smoothness".

## Calendar checks
`Due-macOS --selftest-calendar` and `--selftest-google` write temporary entries, read them back and remove them. Run through `open -a` so macOS can show its Calendar prompt.

## Not reproducible by a reader
The course API key and budget; the on-device model needs Apple Intelligence; the calendar checks need your own Calendar accounts.
