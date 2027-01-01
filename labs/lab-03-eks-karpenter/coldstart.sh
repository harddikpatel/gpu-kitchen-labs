#!/usr/bin/env bash
# Measures one cold start: scales a vLLM deployment from 0 to 1 with no GPU node running,
# waits until it is Ready, then prints where the time went.
#
#   ./coldstart.sh hf     model from Hugging Face   (deployment vllm-hf)
#   ./coldstart.sh s3     model from S3, Run:ai streamer (deployment vllm-s3)
#
# Writes results/coldstart-<mode>-<time>.txt and the vLLM log next to it. Scales back to 0 at the end,
# so Karpenter removes the node after consolidateAfter (1 minute).
set -euo pipefail
cd "$(dirname "$0")"

MODE="${1:-}"
[[ "$MODE" == hf || "$MODE" == s3 ]] || { echo "Usage: $0 hf|s3"; exit 2; }
: "${CLUSTER_NAME:?export CLUSTER_NAME first}"
K="kubectl --context $CLUSTER_NAME -n lab03"
KC="kubectl --context $CLUSTER_NAME"
DEP="vllm-$MODE"
mkdir -p results
OUT="results/coldstart-$MODE-$(date -u +%Y%m%dT%H%M%SZ)"

# A true cold start needs no GPU node yet
if [[ -n "$($KC get nodes -l karpenter.sh/nodepool=gpu -o name)" ]]; then
  echo "A GPU node is still running. Scale everything to 0 and wait until it is gone:"
  echo "  $KC get nodes -l karpenter.sh/nodepool=gpu -w"
  exit 1
fi

ts() { date -u -d "$1" +%s; }
t0=$(date -u +%s)
$K scale deployment "$DEP" --replicas=1
echo "Scaled $DEP to 1 at $(date -u -d @"$t0" +%T) UTC. Waiting for Ready (up to 25 min)..."
$K wait --for=condition=Available "deployment/$DEP" --timeout=1500s
t_ready=$(date -u +%s)

POD=$($K get pod -l app="$DEP" -o jsonpath='{.items[0].metadata.name}')
NODE=$($K get pod "$POD" -o jsonpath='{.spec.nodeName}')
NC=$($KC get nodeclaims -o jsonpath="{.items[?(@.status.nodeName==\"$NODE\")].metadata.name}")
cond() { $KC get "$1" -o jsonpath="{.status.conditions[?(@.type==\"$2\")].lastTransitionTime}"; }

t_nc=$(ts "$($KC get nodeclaim "$NC" -o jsonpath='{.metadata.creationTimestamp}')")
t_launched=$(ts "$(cond "nodeclaim/$NC" Launched)")
t_registered=$(ts "$(cond "nodeclaim/$NC" Registered)")
t_initialized=$(ts "$(cond "nodeclaim/$NC" Initialized)")
t_scheduled=$(ts "$($K get pod "$POD" -o jsonpath='{.status.conditions[?(@.type=="PodScheduled")].lastTransitionTime}')")
t_started=$(ts "$($K get pod "$POD" -o jsonpath='{.status.containerStatuses[0].state.running.startedAt}')")
pulled=$($K get events --field-selector "involvedObject.name=$POD,reason=Pulled" -o jsonpath='{.items[0].message}')
$K logs "$POD" > "$OUT-vllm.log"
capacity=$($KC get node "$NODE" -o jsonpath='{.metadata.labels.karpenter\.sh/capacity-type}')

{
  echo "Cold start: $DEP on $NODE ($capacity), nodeclaim $NC"
  printf '%-44s %6s s\n' \
    "Scale to 1 -> NodeClaim created"           $((t_nc - t0)) \
    "NodeClaim created -> EC2 instance launched" $((t_launched - t_nc)) \
    "Launched -> node registered"               $((t_registered - t_launched)) \
    "Registered -> initialized (GPU advertised)" $((t_initialized - t_registered)) \
    "Initialized -> pod scheduled"              $((t_scheduled - t_initialized)) \
    "Pod scheduled -> container started (pull)" $((t_started - t_scheduled)) \
    "Container started -> Ready (model load)"   $((t_ready - t_started)) \
    "TOTAL scale to 1 -> Ready"                 $((t_ready - t0))
  echo "Image pull: ${pulled:-event expired}"
  echo "vLLM log lines:"
  grep -E "Loading weights took|Model loading took|Loading safetensors|streamer|GPU KV cache size|torch.compile takes|Graph capturing finished|init engine" "$OUT-vllm.log" | sed 's/.*INFO [0-9-]* [0-9:]* //' | head -12
} | tee "$OUT.txt"

echo "Scaling $DEP back to 0. Karpenter removes the node about 1 minute later."
$K scale deployment "$DEP" --replicas=0
