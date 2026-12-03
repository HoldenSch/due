# Probe findings (Nov 29, 2026)

Raw data: `probe_results.json` (24 calls, a few cents). Scripts: `probe_proxy.py`, `fm_check.swift`.
Only 5 inputs were used, so every quality statement below is anecdotal. Those 5 inputs are burned: keep them out of the test set.

## Course proxy (https://api.cs2680.com/v1, key from ~/.cs2680_env)
- Live models: `expert`, `standard`, `starter`, plus two embedding models. The Luna / Haiku / Gemini names from the course price page return 404 with this key.
  A separate project key or base URL may exist (check Canvas); until then they are not usable.
- All three tiers list `json_mode` and `structured_outputs`; `response_format` json_schema worked on all three.
- Latency (warm, ~160-token prompt): starter 0.3-0.55 s, standard ~0.55 s, expert ~0.6-0.7 s.
  With a ~2.3k-token prompt: starter 0.4-0.55 s, expert 4.0 s (cache hit did not speed it up).
- `reasoning_effort` on `standard` made no visible difference in schema mode (0 reasoning chars either way).
- `logprobs` is not returned on any tier. Deferral must use rules and agreement sampling.
- Prefix caching works (cached_tokens reported; a 20 s gap kept the prefix). Earlier probe: gone at 180 s.
- Pricing per 1M tokens in/out: starter 0.01/0.04, standard 0.08/0.28 (cached 0.004), expert 2.00/10.00 (cached 0.10).

## Quality on 5 Due-style inputs (anecdotal)
| tier | valid JSON | kind correct | notes |
|---|---|---|---|
| starter | 4/5 | 3/5 | one run looped to the token limit; garbled title and phrases |
| standard | 5/5 | 5/5 | flagged "next tues" as ambiguous |
| expert | 5/5 | 5/5 | never flagged ambiguity; missed that "due 11:59pm" has no date |

Both strong tiers set `kind=timed` with `date_phrase=null` for "cs2680 assignment 3 due 11:59pm": a missing date must be caught by a rule (timed item with no date phrase), not by the model's `ambiguous` flag.

## Apple Foundation Models on this Mac (M2 Pro, macOS 26.6, Xcode 26.4)
- Runs from an unsigned command-line tool; `availability: available`; `contextSize: 4096`.
- 0.7-2.3 s per parse. Quality was poor on 5 inputs: kind wrong on 2/5, invented durations (coffee -> 180 min), invented "today / in the afternoon" for an undated note.
- Not yet tested: iPhone, free-account signing on a device, sandboxed app.

## Working conclusion
`standard` (schema mode, reasoning not engaged) is the default candidate: ~$0.0002 per uncached parse at a 2.5k-token prompt, ~0.5 s, 5/5 on the probe. `expert` is the stronger tier. `starter` and Apple's on-device model are bake-off arms that look weak. The bake-off decides.
