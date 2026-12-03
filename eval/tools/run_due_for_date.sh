#!/bin/bash
# Runs Due on the 78 competitor-pack sentences as if typed at a given moment, against the key re-derived for that moment, so Due is
# compared with the other tools on the SAME day. usage: eval/tools/run_due_for_date.sh 2026-12-02T14:00
set -eu
NOW=$1; DAY=${NOW%%T*}
cd "$(dirname "$0")/../../Due"
source ~/.cs2680_env
python3 ../eval/tools/relabel.py --gold "$NOW" ../eval/competitor/gold_$DAY.csv
swift build -q 2>&1 | grep error || true
.build/debug/due-eval --gold ../eval/competitor/gold_$DAY.csv --label duenow-$DAY --now "$NOW" --model standard --fallback expert --concurrency 2 --max-rpm 40 | grep -E "final accuracy|wrote"
