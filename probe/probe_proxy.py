#!/usr/bin/env python3
"""Probe the course proxy for what Due needs: JSON-schema output, latency, caching, reasoning control, logprobs.

Usage: source ~/.cs2680_env && python3 probe_proxy.py
The key is read from CS2680_API_KEY and is never printed or written.
Spend is tiny (a few dozen short calls); MAX_CALLS caps it.
"""
import json, os, sys, time, urllib.request, urllib.error

BASE = "https://api.cs2680.com/v1"
KEY = os.environ.get("CS2680_API_KEY")
if not KEY:
    sys.exit("CS2680_API_KEY not set (source ~/.cs2680_env)")
UA = "due-probe/0.1"  # Cloudflare 403s the default Python UA
MAX_CALLS = 60
calls = 0

SYSTEM = """You parse one line of text from a student's to-do app into JSON.
Today is Sunday, 2026-11-29. Time zone America/New_York.
Categories: CS2680, Recruiting, Personal.
kind is one of: timed (has a clock time), date_only (a date, no time), ongoing (no date; keep in view).
Copy date_phrase and time_phrase verbatim from the input, or null. Do not compute dates.
duration_min is an integer or null. reminders_min lists minutes-before offsets (may be empty).
ambiguous is true if a reasonable person could read the date or time two ways."""

SCHEMA = {
    "type": "object",
    "properties": {
        "title": {"type": "string"},
        "category": {"type": "string", "enum": ["CS2680", "Recruiting", "Personal"]},
        "kind": {"type": "string", "enum": ["timed", "date_only", "ongoing"]},
        "date_phrase": {"type": ["string", "null"]},
        "time_phrase": {"type": ["string", "null"]},
        "duration_min": {"type": ["integer", "null"]},
        "reminders_min": {"type": "array", "items": {"type": "integer"}},
        "ambiguous": {"type": "boolean"},
    },
    "required": ["title", "category", "kind", "date_phrase", "time_phrase", "duration_min", "reminders_min", "ambiguous"],
    "additionalProperties": False,
}

INPUTS = [
    "coffee w/ priya fri 3pm",
    "finish blog draft by dec 8",
    "keep in mind: try the ramen place near campus",
    "interview with acme next tues 2pm for 45 min",
    "cs2680 assignment 3 due 11:59pm",
]


def call(model, text, extra=None, system=SYSTEM, schema=True):
    global calls
    if calls >= MAX_CALLS:
        sys.exit("MAX_CALLS reached")
    calls += 1
    body = {"model": model, "max_tokens": 600, "temperature": 0,
            "messages": [{"role": "system", "content": system}, {"role": "user", "content": text}]}
    if schema:
        body["response_format"] = {"type": "json_schema", "json_schema": {"name": "item", "strict": True, "schema": SCHEMA}}
    if extra:
        body.update(extra)
    req = urllib.request.Request(BASE + "/chat/completions", data=json.dumps(body).encode(),
                                 headers={"Authorization": "Bearer " + KEY, "Content-Type": "application/json", "User-Agent": UA})
    t0 = time.time()
    try:
        with urllib.request.urlopen(req, timeout=90) as r:
            d = json.load(r)
        err = None
    except urllib.error.HTTPError as e:
        d, err = None, f"HTTP {e.code}: {e.read()[:200].decode(errors='replace')}"
    except Exception as e:
        d, err = None, repr(e)
    dt = time.time() - t0
    out = {"model": model, "input": text, "latency_s": round(dt, 2), "error": err}
    if d:
        ch = d["choices"][0]
        msg = ch["message"]
        content = msg.get("content") or ""
        try:
            parsed = json.loads(content)
            valid = all(k in parsed for k in SCHEMA["required"])
        except Exception:
            parsed, valid = None, False
        out.update({"finish": ch.get("finish_reason"), "valid_json": valid, "parsed": parsed,
                    "reasoning_chars": len(msg.get("reasoning_content") or ""),
                    "usage": d.get("usage"), "has_logprobs": ch.get("logprobs") is not None})
        if not valid:
            out["raw"] = content[:300]
    return out


results = []
for model in ["starter", "standard", "expert"]:
    for text in INPUTS:
        r = call(model, text)
        results.append(r)
        p = r.get("parsed") or {}
        print(f"{model:9} {r['latency_s']:5.2f}s valid={r.get('valid_json')} kind={p.get('kind')} amb={p.get('ambiguous')} | {text}  {r.get('error') or ''}")

print("\n-- reasoning control on standard --")
for eff in ["none", "low"]:
    r = call("standard", INPUTS[0], extra={"reasoning_effort": eff})
    r["probe"] = f"standard reasoning_effort={eff}"
    results.append(r)
    u = r.get("usage") or {}
    print(f"effort={eff}: {r['latency_s']}s valid={r.get('valid_json')} reasoning_chars={r.get('reasoning_chars')} completion_tokens={u.get('completion_tokens')} {r.get('error') or ''}")

print("\n-- logprobs on each tier --")
for model in ["starter", "standard", "expert"]:
    r = call(model, INPUTS[0], extra={"logprobs": True, "top_logprobs": 2})
    r["probe"] = f"{model} logprobs"
    results.append(r)
    print(f"{model}: logprobs_returned={r.get('has_logprobs')} {r.get('error') or ''}")

print("\n-- caching: same long prefix twice, then after 20s --")
long_sys = SYSTEM + "\nExamples:\n" + "\n".join(f"- input: example {i} dinner with sam on thu at 6pm -> timed" for i in range(120))
for model in ["starter", "expert"]:
    for wait in [0, 20]:
        time.sleep(wait)
        r = call(model, "lunch with jo tomorrow noon", system=long_sys)
        r["probe"] = f"{model} cache wait={wait}"
        results.append(r)
        u = r.get("usage") or {}
        print(f"{model} wait={wait}: {r['latency_s']}s prompt_tokens={u.get('prompt_tokens')} usage={json.dumps(u)[:260]}")

os.makedirs(os.path.dirname(os.path.abspath(__file__)), exist_ok=True)
path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "probe_results.json")
with open(path, "w") as f:
    json.dump(results, f, indent=1)
print(f"\n{calls} calls; wrote {path}")
