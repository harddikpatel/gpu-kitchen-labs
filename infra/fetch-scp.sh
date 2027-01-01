#!/usr/bin/env bash
# fetch-scp.sh <results-dir-name> <local-dir>
# Copies /home/ubuntu/hf-cache/results/<results-dir-name> from the lab instance over SSH tunnelled through SSM.
# The instance keeps no inbound port and no key pair: a one-time ed25519 key is added to ubuntu's
# authorized_keys with AWS-RunShellScript, used for one tar stream, then removed again on exit.
# Needs the session-manager-plugin locally and ssm:StartSession / ssm:SendCommand on the instance.
# Same excludes as the labs' fetch.sh: GSM8K per-question samples and AIPerf per-request files stay on the instance.
set -euo pipefail
name=$1; out=$2
[[ $name =~ ^[A-Za-z0-9._-]+$ ]] || { echo "bad results dir name: $name" >&2; exit 1; }
export AWS_PROFILE=${AWS_PROFILE:-default} REGION=${REGION:-us-east-1}
IID=${IID:-$(terraform -chdir="$(dirname "$0")/ec2-gpu-box" output -raw instance_id 2>/dev/null || true)}
[[ $IID == i-* ]] || { echo "no instance id: set IID or run from a live ec2-gpu-box state" >&2; exit 1; }

tmp=$(mktemp -d); tag="fetch-scp-$(date +%s)-$RANDOM"
ssh-keygen -q -t ed25519 -N "" -C "$tag" -f "$tmp/key"
pub=$(cat "$tmp/key.pub")

run() {  # run one shell command on the instance as root and wait for it
  local params cid
  params=$(python3 -c 'import json,sys; print(json.dumps({"commands":[sys.argv[1]]}))' "$1")
  cid=$(aws ssm send-command --region "$REGION" --instance-ids "$IID" --document-name AWS-RunShellScript \
    --parameters "$params" --query Command.CommandId --output text)
  aws ssm wait command-executed --region "$REGION" --command-id "$cid" --instance-id "$IID"
}

cleanup() {
  run "sed -i '/ $tag\$/d' /home/ubuntu/.ssh/authorized_keys" || echo "WARNING: key $tag may still be in authorized_keys" >&2
  rm -rf "$tmp"
}
trap cleanup EXIT

run "install -d -m 700 -o ubuntu -g ubuntu /home/ubuntu/.ssh && echo '$pub' >> /home/ubuntu/.ssh/authorized_keys && chown ubuntu:ubuntu /home/ubuntu/.ssh/authorized_keys && chmod 600 /home/ubuntu/.ssh/authorized_keys"

mkdir -p "$out"
# The host key is accepted on first use into a throwaway known_hosts: the SSM tunnel itself is
# authenticated by AWS, and the instance is new for every lab.
ssh -i "$tmp/key" -o IdentitiesOnly=yes -o StrictHostKeyChecking=accept-new -o UserKnownHostsFile="$tmp/known_hosts" \
  -o ProxyCommand="aws ssm start-session --region $REGION --target %h --document-name AWS-StartSSHSession --parameters portNumber=%p" \
  "ubuntu@$IID" "tar czf - -C /home/ubuntu/hf-cache/results --exclude='samples_*.jsonl' --exclude='inputs.json' --exclude='profile_export.jsonl' '$name'" \
  | tar xzf - -C "$out"
ls "$out/$name"
