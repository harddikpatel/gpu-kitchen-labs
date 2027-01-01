#!/usr/bin/env bash
# Cleanup helper for the lab stacks.
#
#   ./verify-clean.sh                       Read-only: list anything left in AWS. Exit 1 if something is found.
#   ./verify-clean.sh --pre-destroy <ctx>   EKS labs only, run BEFORE `terraform destroy`:
#                                           delete lab workloads and Karpenter NodePools in kube context <ctx>,
#                                           wait until Karpenter has removed its nodes, delete the EC2NodeClasses
#                                           (Karpenter then removes the instance profiles it made), then run the AWS check.
#                                           Refuses unless <ctx> is an EKS cluster named upskill* in ACCOUNT_ID.
#
# Why the pre-destroy step: Karpenter nodes, load balancers and EBS volumes created from inside
# Kubernetes are not in Terraform state. If the cluster is destroyed first, they stay behind,
# keep billing, and block the VPC delete.
#
# Env: ACCOUNT_ID (12 digits, required for --pre-destroy), AWS_PROFILE (default "default"), REGION (default us-east-1).
set -euo pipefail

export AWS_PROFILE="${AWS_PROFILE:-default}"
REGION="${REGION:-us-east-1}"
# Sandbox account: --pre-destroy refuses any cluster outside it.
ACCOUNT_ID="${ACCOUNT_ID:-}"
TAG_KEY=project
TAG_VALUE=gpu-kitchen-labs
# Namespaces that belong to the cluster itself and are never deleted.
KEEP_NS="default kube-system kube-public kube-node-lease karpenter"
# EKS Auto Mode built-in NodePools are managed by EKS and are never deleted.
KEEP_NODEPOOLS="general-purpose system"
WAIT_SECONDS=900

pre_destroy() {
  local ctx="$1"
  local k="kubectl --context $ctx"

  # Guard: only act on an upskill EKS cluster in the sandbox account, never on another cluster.
  if [[ ! "$ACCOUNT_ID" =~ ^[0-9]{12}$ ]]; then
    echo "Refused: set ACCOUNT_ID to your 12-digit sandbox account ID."
    exit 2
  fi
  local cluster
  cluster=$(kubectl config view -o jsonpath="{.contexts[?(@.name==\"$ctx\")].context.cluster}")
  if [[ ! "$cluster" =~ ^arn:aws:eks:[a-z0-9-]+:${ACCOUNT_ID}:cluster/upskill ]]; then
    echo "Refused: context '$ctx' points to cluster '${cluster:-unknown}'."
    echo "Only arn:aws:eks:<region>:${ACCOUNT_ID}:cluster/upskill* is allowed."
    exit 2
  fi

  echo "== Pre-destroy cleanup in kube context: $ctx ($cluster)"
  $k cluster-info >/dev/null

  # 1. Workloads: lab namespaces (deployments, LoadBalancer services, PVCs go with them)
  local ns_list=()
  for ns in $($k get ns -o jsonpath='{.items[*].metadata.name}'); do
    [[ " $KEEP_NS " == *" $ns "* ]] || ns_list+=("$ns")
  done
  # In kept namespaces only remove what creates AWS resources
  local lb_default
  lb_default=$($k get svc -A -o jsonpath='{range .items[?(@.spec.type=="LoadBalancer")]}{.metadata.namespace}/{.metadata.name}{"\n"}{end}')
  local nodepools=()
  for np in $($k get nodepools -o jsonpath='{.items[*].metadata.name}' 2>/dev/null); do
    [[ " $KEEP_NODEPOOLS " == *" $np "* ]] || nodepools+=("$np")
  done

  echo "Will delete:"
  echo "  namespaces : ${ns_list[*]:-none}"
  echo "  LB services: $(echo "$lb_default" | grep -c . || true) (all namespaces)"
  echo "  ingresses  : all, in all namespaces"
  echo "  PVCs       : all, in namespace default"
  echo "  NodePools  : ${nodepools[*]:-none}"
  echo "  EC2NodeClasses: all"
  read -r -p "Type 'delete' to continue: " answer
  [[ "$answer" == "delete" ]] || { echo "Aborted."; exit 2; }

  echo "-- 1/5 ingresses and LoadBalancer services (releases ALB/NLB)"
  $k delete ingress -A --all --wait=true --timeout=300s || true
  while read -r item; do
    [[ -n "$item" ]] && $k delete svc -n "${item%%/*}" "${item##*/}" --wait=true --timeout=300s
  done <<<"$lb_default"

  echo "-- 2/5 lab namespaces (workloads, PVCs, EBS volumes)"
  for ns in "${ns_list[@]}"; do
    $k delete ns "$ns" --wait=true --timeout=600s
  done
  $k delete pvc -n default --all --wait=true --timeout=300s || true

  echo "-- 3/5 Karpenter NodePools (drains and terminates their nodes)"
  for np in "${nodepools[@]}"; do
    $k delete nodepool "$np" --wait=true --timeout=600s
  done

  echo "-- 4/5 wait for Karpenter NodeClaims to be gone"
  local end=$(( $(date +%s) + WAIT_SECONDS ))
  local left=""
  while :; do
    left=""
    for nc in $($k get nodeclaims -o jsonpath='{range .items[*]}{.metadata.name}:{.metadata.labels.karpenter\.sh/nodepool}{" "}{end}' 2>/dev/null); do
      [[ " $KEEP_NODEPOOLS " == *" ${nc##*:} "* ]] || left+="${nc%%:*} "
    done
    [[ -z "$left" ]] && break
    [[ $(date +%s) -ge $end ]] && { echo "NodeClaims still present after ${WAIT_SECONDS}s: $left"; exit 1; }
    sleep 15
  done
  echo "-- 5/5 EC2NodeClasses (Karpenter deletes the instance profiles it created for them)"
  # A leftover instance profile keeps the node role attached, and terraform destroy then fails on that role.
  $k delete ec2nodeclasses --all --wait=true --timeout=300s 2>/dev/null || true

  echo "Kubernetes side clean. Now run: terraform destroy"
}

aws_check() {
  local found=0

  echo "== AWS check: profile $AWS_PROFILE, region $REGION"

  echo "-- Instances (tag $TAG_KEY=$TAG_VALUE or Karpenter-launched), not terminated"
  local inst
  inst=$(aws ec2 describe-instances --region "$REGION" \
    --filters "Name=instance-state-name,Values=pending,running,stopping,stopped" \
    --query "Reservations[].Instances[?Tags[?(Key=='$TAG_KEY' && Value=='$TAG_VALUE') || Key=='karpenter.sh/nodepool']].[InstanceId,InstanceType,State.Name]" \
    --output text)
  [[ -n "$inst" ]] && { echo "$inst"; found=1; } || echo "none"

  echo "-- Unattached EBS volumes"
  local vols
  vols=$(aws ec2 describe-volumes --region "$REGION" --filters Name=status,Values=available \
    --query 'Volumes[].[VolumeId,Size,CreateTime]' --output text)
  [[ -n "$vols" ]] && { echo "$vols"; found=1; } || echo "none"

  echo "-- Load balancers (all, sandbox account)"
  local lbs
  lbs=$(aws elbv2 describe-load-balancers --region "$REGION" --query 'LoadBalancers[].[LoadBalancerName,Type]' --output text)
  [[ -n "$lbs" ]] && { echo "$lbs"; found=1; } || echo "none"

  echo "-- EKS clusters"
  local eks
  eks=$(aws eks list-clusters --region "$REGION" --query 'clusters[]' --output text)
  [[ -n "$eks" ]] && { echo "$eks"; found=1; } || echo "none"

  echo "-- IAM instance profiles named upskill* (Karpenter makes one per EC2NodeClass)"
  local profiles
  profiles=$(aws iam list-instance-profiles --query "InstanceProfiles[?starts_with(InstanceProfileName,'upskill')].InstanceProfileName" --output text)
  [[ -n "$profiles" ]] && { echo "$profiles"; found=1; } || echo "none"

  echo "-- Other resources still tagged $TAG_KEY=$TAG_VALUE"
  local tagged
  tagged=$(aws resourcegroupstaggingapi get-resources --region "$REGION" \
    --tag-filters "Key=$TAG_KEY,Values=$TAG_VALUE" \
    --query 'ResourceTagMappingList[].ResourceARN' --output text | tr '\t' '\n' | grep -v ':instance/' || true)
  # The tagging API can list deleted resources for a while: confirm EC2 ARNs with EC2 itself.
  local live="" arn id
  for arn in $tagged; do
    id="${arn##*/}"
    local err=""
    case "$arn" in
      *:volume/*)              err=$(aws ec2 describe-volumes --region "$REGION" --volume-ids "$id" 2>&1 >/dev/null) || true ;;
      *:security-group/*)      err=$(aws ec2 describe-security-groups --region "$REGION" --group-ids "$id" 2>&1 >/dev/null) || true ;;
      *:security-group-rule/*) err=$(aws ec2 describe-security-group-rules --region "$REGION" --security-group-rule-ids "$id" 2>&1 >/dev/null) || true ;;
      *:network-interface/*)   err=$(aws ec2 describe-network-interfaces --region "$REGION" --network-interface-ids "$id" 2>&1 >/dev/null) || true ;;
      # Karpenter launches each node with an instant fleet and never deletes the record.
      # An instant fleet never relaunches; skip it once it has no running instances.
      *:fleet/*)
        local ftype fleft
        ftype=$(aws ec2 describe-fleets --region "$REGION" --fleet-ids "$id" \
          --query 'Fleets[0].[Type,FleetState]' --output text 2>/dev/null) || true
        fleft=$(aws ec2 describe-fleet-instances --region "$REGION" --fleet-id "$id" \
          --query 'length(ActiveInstances)' --output text 2>/dev/null) || fleft=""
        [[ "$ftype" == deleted* || "$ftype" == *$'\t'deleted* ]] && continue
        [[ "$ftype" == instant* && "$fleft" == 0 ]] && continue ;;
      # A closed or cancelled spot request costs nothing and drops out of the list after a few hours.
      *:spot-instances-request/*)
        local sstate
        sstate=$(aws ec2 describe-spot-instance-requests --region "$REGION" --spot-instance-request-ids "$id" \
          --query 'SpotInstanceRequests[0].State' --output text 2>&1) || true
        [[ "$sstate" == closed || "$sstate" == cancelled || "$sstate" == *NotFound* ]] && continue ;;
    esac
    # Skip only when EC2 says the resource is gone; any other error keeps it in the report.
    [[ "$err" == *NotFound* ]] && continue
    live+="$arn"$'\n'
  done
  live="${live%$'\n'}"
  [[ -n "$live" ]] && { echo "$live"; found=1; } || echo "none"

  if [[ $found -eq 0 ]]; then
    echo "CLEAN: nothing billable left."
  else
    echo "NOT CLEAN: check the items above."
    exit 1
  fi
}

case "${1:-}" in
  --pre-destroy)
    [[ -n "${2:-}" ]] || { echo "Usage: $0 --pre-destroy <kube-context>"; exit 2; }
    pre_destroy "$2"
    aws_check
    ;;
  "")
    aws_check
    ;;
  *)
    echo "Usage: $0 [--pre-destroy <kube-context>]"; exit 2
    ;;
esac
