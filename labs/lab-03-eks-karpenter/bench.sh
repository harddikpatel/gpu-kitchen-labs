#!/usr/bin/env bash
# Quick load check on the running vLLM pod, to compare with the EC2 labs:
# 1,024 tokens in, 128 out, 160 requests at concurrency 16. The client runs inside the pod,
# so no port is opened and the network is not part of the numbers.
#
#   ./bench.sh hf|s3
set -euo pipefail
cd "$(dirname "$0")"
MODE="${1:-}"
[[ "$MODE" == hf || "$MODE" == s3 ]] || { echo "Usage: $0 hf|s3"; exit 2; }
: "${CLUSTER_NAME:?export CLUSTER_NAME first}"
mkdir -p results
OUT="results/bench-$MODE-c16-$(date -u +%Y%m%dT%H%M%SZ).txt"
kubectl --context "$CLUSTER_NAME" -n lab03 exec "deploy/vllm-$MODE" -- \
  vllm bench serve --base-url http://127.0.0.1:8000 --model qwen2.5-7b \
    --tokenizer Qwen/Qwen2.5-7B-Instruct --dataset-name random \
    --random-input-len 1024 --random-output-len 128 --ignore-eos \
    --num-prompts 160 --max-concurrency 16 --seed 1234 | tee "$OUT"
