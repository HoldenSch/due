#!/bin/bash
# Replays the saved final-* cloud outputs of every set through the current code (no API) and prints pooled schedule-field accuracy.
# usage: eval/tools/replay_all.sh <label>      results go to eval/runs/*_<label>-<set>
set -u
lab=$1
cd "$(dirname "$0")/../../Due"
swift build -q 2>&1 | grep error
sets=("dev_claude:" "dev_hard_claude:" "holdout_claude:" "holdout2_agent:" "holdout3_agent:" "holdout4_agent:" "mine_claude_for_holden:" "p5_dictation_agent:" "p6_adult_agent:--ignore-category" "p7_dayfirst_agent:--day-first" "p8_swe_agent:--ignore-category" "p9_telegraphic_agent:" "q1_voice_agent:" "q2_dayfirst_agent:--day-first" "q3_teacher_agent:--ignore-category" "q4_invite_agent:--ignore-category" "q5_esl_agent:" "r1_retiree_agent:--ignore-category" "r2_freelancer_agent:--ignore-category" "r3_highschool_agent:" "r4_travel_agent:--ignore-category" "r5_autocorrect_agent:")
ok=0; n=0
for s in "${sets[@]}"; do
  f=${s%%:*}; fl=${s#*:}
  src=$(ls -d ../eval/runs/*_final-$f | tail -1)
  .build/debug/due-eval --gold ../dataset/$f.csv --label $lab-$f --replay "$src" --schedule-only $fl > /dev/null 2>&1
  d=$(ls -d ../eval/runs/*_$lab-$f | tail -1)
  read a b < <(python3 -c "
import json;r=[json.loads(l) for l in open('$d/results.jsonl')];print(sum(1 for x in r if x.get('finalCorrect')),len(r))")
  echo "$f $a/$b"; ok=$((ok+a)); n=$((n+b))
done
echo "POOLED $ok/$n"
