#!/usr/bin/env bash
# push.sh: copies the run kit to /home/ubuntu/lab02c on the instance.
set -euo pipefail
cd "$(dirname "$0")"
B=$(tar czf - lib.sh run-*.sh | base64 -w0)
./ssm.sh 120 "mkdir -p /home/ubuntu/lab02c && echo $B | base64 -d | tar xzf - -C /home/ubuntu/lab02c && chown -R ubuntu /home/ubuntu/lab02c && ls /home/ubuntu/lab02c"
