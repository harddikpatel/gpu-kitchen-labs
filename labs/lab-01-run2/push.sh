#!/usr/bin/env bash
# push.sh: copies the run kit to /home/ubuntu/run2 on the instance.
set -euo pipefail
cd "$(dirname "$0")"
B=$(tar czf - lib.sh run-bf16.sh run-awq.sh run-fp8kv.sh run-fp8kvs.sh quality.py prompts.jsonl | base64 -w0)
./ssm.sh 120 "mkdir -p /home/ubuntu/run2 && echo $B | base64 -d | tar xzf - -C /home/ubuntu/run2 && chown -R ubuntu /home/ubuntu/run2 && ls /home/ubuntu/run2"
