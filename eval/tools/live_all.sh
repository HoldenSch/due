#!/bin/bash
# Live runs on every labeled set with a frozen copy of the binary (so source edits cannot leak into a run), one request stream only,
# at most 50 requests a minute (course staff asked for far fewer than 100). usage: live_all.sh <due-eval binary> <label prefix> [agree]
set -u
BIN=$1; PFX=$2; MODE=${3:-score}
MODEL_FLAGS=${MODEL_FLAGS:---model standard --fallback expert}   # e.g. "--model expert --fallback expert" or "--direct --model standard"
cd "$(dirname "$0")/../../Due"
source ~/.cs2680_env
sets=("dev_claude:" "dev_hard_claude:" "holdout_claude:" "holdout2_agent:" "holdout3_agent:" "holdout4_agent:" "mine_claude_for_holden:" "p5_dictation_agent:" "p6_adult_agent:--ignore-category" "p7_dayfirst_agent:--day-first" "p8_swe_agent:--ignore-category" "p9_telegraphic_agent:" "q1_voice_agent:" "q2_dayfirst_agent:--day-first" "q3_teacher_agent:--ignore-category" "q4_invite_agent:--ignore-category" "q5_esl_agent:" "r1_retiree_agent:--ignore-category" "r2_freelancer_agent:--ignore-category" "r3_highschool_agent:" "r4_travel_agent:--ignore-category" "r5_autocorrect_agent:" "s1_recurrence_agent:")
for s in "${sets[@]}"; do
  f=${s%%:*}; fl=${s#*:}
  if [ "$MODE" = "agree" ]; then
    $BIN --gold ../dataset/$f.csv --label $PFX-$f --agree 2 --temperature 0.8 --model standard --fallback expert --concurrency 2 --max-rpm 50 ${fl/--ignore-category/} > /dev/null 2>&1
  else
    $BIN --gold ../dataset/$f.csv --label $PFX-$f $MODEL_FLAGS --concurrency 2 --max-rpm 50 $fl > /dev/null 2>&1
  fi
  echo "done $f $(date +%H:%M)"
done
