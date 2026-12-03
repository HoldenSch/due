#!/bin/bash
# Re-runs every labeled set on the current code (about 25 minutes, under $0.20) and writes eval/runs/*_final-<set>.
# Then: python3 eval/tools/write_generalization.py && python3 eval/figures.py && eval/render_png.sh
set -u
cd "$(dirname "$0")/../../Due"
source ~/.cs2680_env
swift build -q
sets=("dev_claude:" "dev_hard_claude:" "holdout_claude:" "holdout2_agent:" "holdout3_agent:" "holdout4_agent:" "mine_claude_for_holden:" "p5_dictation_agent:" "p6_adult_agent:--ignore-category" "p7_dayfirst_agent:--day-first" "p8_swe_agent:--ignore-category" "p9_telegraphic_agent:" "q1_voice_agent:" "q2_dayfirst_agent:--day-first" "q3_teacher_agent:--ignore-category" "q4_invite_agent:--ignore-category" "q5_esl_agent:" "r1_retiree_agent:--ignore-category" "r2_freelancer_agent:--ignore-category" "r3_highschool_agent:" "r4_travel_agent:--ignore-category" "r5_autocorrect_agent:")
for s in "${sets[@]}"; do
  f=${s%%:*}; fl=${s#*:}
  swift run -q due-eval --gold ../dataset/$f.csv --label final-$f --model standard --fallback expert --concurrency 2 --max-rpm 50 $fl > /dev/null 2>&1
  echo "done $f"
done
