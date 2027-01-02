#!/usr/bin/env bash
# phase.sh <phase>: runs one phase script on the instance (see README for the list).
set -euo pipefail
cd "$(dirname "$0")"
./ssm.sh 3600 "bash /home/ubuntu/lab02c/run-$1.sh 2>&1"
