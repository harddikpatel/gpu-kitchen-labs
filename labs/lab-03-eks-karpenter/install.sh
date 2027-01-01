#!/usr/bin/env bash
# Installs the lab 03 add-ons on the eks-gpu cluster: Karpenter, the NVIDIA device plugin,
# dcgm-exporter, the GPU EC2NodeClass and NodePool, and the lab namespace with its service accounts.
# Run after `terraform apply` in infra/eks-gpu, with the exports from `terraform output -raw install_env`.
# Safe to run again: every step is an upgrade or apply.
set -euo pipefail
cd "$(dirname "$0")"

for v in CLUSTER_NAME CLUSTER_ENDPOINT KARPENTER_QUEUE KARPENTER_NODE_ROLE MODELS_BUCKET; do
  [[ -n "${!v:-}" ]] || { echo "Missing $v: paste the exports from terraform output -raw install_env"; exit 2; }
done
# Guard: act only on the lab cluster, never on whatever context happens to be current
[[ "$CLUSTER_NAME" == upskill* ]] || { echo "Refused: CLUSTER_NAME must start with upskill"; exit 2; }
K="kubectl --context $CLUSTER_NAME"
H="helm --kube-context $CLUSTER_NAME"
$K cluster-info >/dev/null

KARPENTER_VERSION=1.16.0
DEVICE_PLUGIN_VERSION=0.20.2
DCGM_EXPORTER_VERSION=4.10.0

echo "-- Karpenter $KARPENTER_VERSION (one replica on the system node)"
$H upgrade --install karpenter oci://public.ecr.aws/karpenter/karpenter --version "$KARPENTER_VERSION" \
  --namespace kube-system --wait \
  --set settings.clusterName="$CLUSTER_NAME" \
  --set settings.clusterEndpoint="$CLUSTER_ENDPOINT" \
  --set settings.interruptionQueue="$KARPENTER_QUEUE" \
  --set replicas=1 \
  --set dnsPolicy=Default \
  --set-string nodeSelector."karpenter\.sh/controller"=true

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

echo "-- NVIDIA device plugin $DEVICE_PLUGIN_VERSION (GPU nodes only)"
# The chart's default affinity needs Node Feature Discovery labels, which this cluster doesn't have.
# Karpenter's own label marks the GPU nodes instead.
cat > "$TMP/device-plugin.yaml" <<'YAML'
affinity: null
nodeSelector:
  karpenter.k8s.aws/instance-gpu-manufacturer: nvidia
YAML
$H upgrade --install nvidia-device-plugin nvidia-device-plugin \
  --repo https://nvidia.github.io/k8s-device-plugin --version "$DEVICE_PLUGIN_VERSION" \
  --namespace nvidia-device-plugin --create-namespace -f "$TMP/device-plugin.yaml"

echo "-- dcgm-exporter $DCGM_EXPORTER_VERSION (GPU metrics on :9400, GPU nodes only)"
cat > "$TMP/dcgm.yaml" <<'YAML'
serviceMonitor:
  enabled: false
nodeSelector:
  karpenter.k8s.aws/instance-gpu-manufacturer: nvidia
tolerations:
  - key: nvidia.com/gpu
    operator: Exists
    effect: NoSchedule
YAML
$H upgrade --install dcgm-exporter dcgm-exporter \
  --repo https://nvidia.github.io/dcgm-exporter/helm-charts --version "$DCGM_EXPORTER_VERSION" \
  --namespace gpu-monitoring --create-namespace -f "$TMP/dcgm.yaml"

echo "-- GPU EC2NodeClass and NodePool"
envsubst '${CLUSTER_NAME} ${KARPENTER_NODE_ROLE}' < ec2nodeclass.yaml | $K apply -f -
$K apply -f nodepool-gpu.yaml

echo "-- Namespace lab03 and service accounts (Pod Identity roles come from Terraform)"
$K create namespace lab03 --dry-run=client -o yaml | $K apply -f -
for sa in vllm model-loader; do
  $K -n lab03 create serviceaccount "$sa" --dry-run=client -o yaml | $K apply -f -
done

echo "-- vLLM deployments, both at 0 replicas"
$K apply -f vllm-hf.yaml
envsubst '${MODELS_BUCKET}' < vllm-s3.yaml | $K apply -f -

$K get nodepool,ec2nodeclass
echo "Done. Next: copy the model to S3 (README step 4), then ./coldstart.sh hf"
