#!/usr/bin/env bash
# Run a command. If it fails, post the important part of its output as a
# GitHub annotation (visible on the run page and readable through the public
# API without signing in), then fail the step.
set -o pipefail
log=$(mktemp)
"$@" 2>&1 | tee "$log"
code=${PIPESTATUS[0]}
if [ "$code" -ne 0 ]; then
  msg=$( (grep -nE "error|Error|ERROR|What went wrong|FAILURE|Exception|Expected:|Actual:" "$log" | head -60
          echo '--- last lines ---'
          tail -n 50 "$log") | sed 's/%/%25/g; s/\r//g' | awk 'BEGIN{ORS="%0A"}{print}')
  echo "::error title=$* failed::$msg"
fi
exit "$code"
