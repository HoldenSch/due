#!/bin/bash
# Per-component ablation by replay (no API). For each component name, replays the saved final-* cloud outputs of all 22 sets
# with that component switched off and prints pooled correct/total on date, time, kind, category, asking (duration and
# reminders are not in saved outputs, so san-duration cannot be measured this way).
# usage: eval/tools/ablate_all.sh [name ...]      (no names = all)
set -u
cd "$(dirname "$0")/../../Due"
swift build -q 2>&1 | grep error
OUT=${ABLATE_OUT:-/tmp/due_ablate}; mkdir -p $OUT
sets=("dev_claude:" "dev_hard_claude:" "holdout_claude:" "holdout2_agent:" "holdout3_agent:" "holdout4_agent:" "mine_claude_for_holden:" "p5_dictation_agent:" "p6_adult_agent:--ignore-category" "p7_dayfirst_agent:--day-first" "p8_swe_agent:--ignore-category" "p9_telegraphic_agent:" "q1_voice_agent:" "q2_dayfirst_agent:--day-first" "q3_teacher_agent:--ignore-category" "q4_invite_agent:--ignore-category" "q5_esl_agent:" "r1_retiree_agent:--ignore-category" "r2_freelancer_agent:--ignore-category" "r3_highschool_agent:" "r4_travel_agent:--ignore-category" "r5_autocorrect_agent:")
names=("$@"); [ ${#names[@]} -eq 0 ] && names=(none san-empty san-lifted event-needs-date undated-event daynum-time copied-sentence phrase-promotes idea-note raw-fill specific-over-vague range-end repeat-start spoken preclean slang typos split-resolve ask-bare)
for n in "${names[@]}"; do
  ok=0; tot=0; silent=0
  for s in "${sets[@]}"; do
    f=${s%%:*}; fl=${s#*:}
    src=$(ls -d ../eval/runs/*_final-$f | tail -1)
    extra=""; [ "$n" = "ask-vague" ] && extra="--ask-vague"; [ "$n" = "ask-bare" ] && extra="--ask-bare"; [ "$n" != "none" ] && [ "$n" != "ask-bare" ] && [ "$n" != "ask-vague" ] && extra="--ablate $n"
    rm -rf $OUT/*_ab-$f
    .build/debug/due-eval --gold ../dataset/$f.csv --label ab-$f --replay "$src" --schedule-only --out $OUT $fl $extra > /dev/null 2>&1
    d=$(ls -d $OUT/*_ab-$f | tail -1)
    read a b c < <(python3 -c "
import json;r=[json.loads(l) for l in open('$d/results.jsonl')];print(sum(1 for x in r if x.get('finalCorrect')),len(r),sum(1 for x in r if x.get('silentError')))")
    ok=$((ok+a)); tot=$((tot+b)); silent=$((silent+c))
  done
  echo "$n $ok/$tot silent=$silent"
done
