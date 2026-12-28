#!/usr/bin/env bash
# phase.sh <bf16|awq|fp8kv>: runs one phase script on the instance (about 15-25 min each).
set -euo pipefail
cd "$(dirname "$0")"
./ssm.sh 3600 "bash /home/ubuntu/run2/run-$1.sh 2>&1"
