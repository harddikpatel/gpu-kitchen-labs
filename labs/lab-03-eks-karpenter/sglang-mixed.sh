#!/usr/bin/env bash
# Run 5: does --enable-mixed-chunk close SGLang's gap to vLLM at high concurrency (lab 2b, answer 2)?
# Starts SGLang on the GPU node, runs the lab 2b loads with the flag off, restarts it with the
# flag on, runs them again, then scales back to 0. Both runs use the same node and client.
#
#   ./sglang-mixed.sh
#
# Writes results/sglang-mixed-<time>.txt and both SGLang start logs next to it.
set -euo pipefail
cd "$(dirname "$0")"
: "${CLUSTER_NAME:?export CLUSTER_NAME first}"
K="kubectl --context $CLUSTER_NAME -n lab03"
mkdir -p results
OUT="results/sglang-mixed-$(date -u +%Y%m%dT%H%M%SZ)"

# One GPU only: vLLM must be at 0 first
for d in vllm-hf vllm-s3; do $K scale deployment "$d" --replicas=0; done
$K apply -f sglang.yaml

run() {  # run <tag> <extra args>
  local tag=$1 extra=$2
  $K set env deployment/sglang EXTRA_ARGS="$extra"
  $K scale deployment sglang --replicas=1
  echo "== $tag: waiting for SGLang Ready (up to 25 min)"
  $K rollout status deployment/sglang --timeout=1500s
  $K logs deploy/sglang > "$OUT-start-$tag.log"
  grep -oE "max_total_num_tokens=[0-9]+" "$OUT-start-$tag.log" | head -1 || true
  $K delete job "aiperf-$tag" --ignore-not-found
  TAG=$tag envsubst '${TAG}' < aiperf-job.yaml | $K apply -f -
  echo "== $tag: load running (about 10 min)"
  $K wait --for=condition=Complete "job/aiperf-$tag" --timeout=1800s
  $K logs "job/aiperf-$tag" | grep -E "^$tag-c|FAILED" | tee -a "$OUT.txt"
}

echo "SGLang mixed-chunk check on $CLUSTER_NAME" > "$OUT.txt"
run base ""
run mixed "--enable-mixed-chunk"

echo "Scaling SGLang to 0. Karpenter removes the node about 1 minute later."
$K scale deployment sglang --replicas=0
cat "$OUT.txt"
