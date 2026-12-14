#!/usr/bin/env bash
# Run a command. If it fails, post the important part of its output as a
# GitHub annotation (visible on the run page and readable through the public
# API without signing in), then fail the step.
set -o pipefail
log=$(mktemp)
"$@" 2>&1 | tee "$log"
code=${PIPESTATUS[0]}
if [ "$code" -ne 0 ]; then
  # long lines (stack traces) are cut to 300 characters so the message fits
  msg=$( (grep -niE -A2 "error|What went wrong|FAILURE|Exception|failed for task|Expected:|Actual:" "$log" | head -80
          echo '--- last lines ---'
          tail -n 40 "$log") | cut -c1-300 | sed 's/%/%25/g; s/\r//g' | awk 'BEGIN{ORS="%0A"}{print}')
  echo "::error title=$* failed::$msg"
fi
exit "$code"
