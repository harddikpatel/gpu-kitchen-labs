#!/usr/bin/env bash
# ssm.sh <timeout-seconds> <shell commands...>
# Runs commands on the lab instance with AWS-RunShellScript (sh, not bash) and prints the output.
set -euo pipefail
export AWS_PROFILE=${AWS_PROFILE:-default} REGION=${REGION:-us-east-1}
IID=${IID:-$(terraform -chdir="$(dirname "$0")/../../infra/ec2-gpu-box" output -raw instance_id 2>/dev/null || true)}
# Fallback: find the instance by its Name tag, and stop unless exactly one is running,
# so commands never go to the wrong instance.
if [[ $IID != i-* ]]; then
  IID=$(aws ec2 describe-instances --region $REGION --filters Name=tag:Name,Values=upskill-lab-02b-gpu Name=instance-state-name,Values=running --query "Reservations[].Instances[].InstanceId" --output text)
  [[ $(wc -w <<< "$IID") -eq 1 && $IID == i-* ]] || { echo "expected 1 running lab instance, found: ${IID:-none}" >&2; exit 1; }
fi
T=$1; shift
params=$(python3 -c 'import json,sys; print(json.dumps({"commands":[sys.argv[1]],"executionTimeout":[sys.argv[2]]}))' "$*" "$T")
CID=$(aws ssm send-command --region $REGION --instance-ids $IID --document-name AWS-RunShellScript \
  --timeout-seconds 60 --parameters "$params" --query Command.CommandId --output text)
while :; do
  st=$(aws ssm get-command-invocation --region $REGION --command-id $CID --instance-id $IID --query Status --output text 2>/dev/null || echo Pending)
  case $st in Pending|InProgress|Delayed) sleep 10;; *) break;; esac
done
echo "STATUS=$st"
aws ssm get-command-invocation --region $REGION --command-id $CID --instance-id $IID \
  --query '[StandardOutputContent,StandardErrorContent]' --output text
