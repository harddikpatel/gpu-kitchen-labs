#!/usr/bin/env bash
# push.sh: copies the run kit to /home/ubuntu/lab01b on the instance.
# quality.py and prompts.jsonl come from the run 2 kit, so both runs use the same checks.
set -euo pipefail
cd "$(dirname "$0")"
B=$(tar czf - lib.sh run-*.sh calib.py -C ../lab-01-run2 quality.py prompts.jsonl | base64 -w0)
./ssm.sh 120 "mkdir -p /home/ubuntu/lab01b && echo $B | base64 -d | tar xzf - -C /home/ubuntu/lab01b && chown -R ubuntu /home/ubuntu/lab01b && ls /home/ubuntu/lab01b"
