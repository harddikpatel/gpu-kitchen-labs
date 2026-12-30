#!/usr/bin/env bash
# fetch.sh <local-dir>: copies the results folder off the instance in 20 KB base64 chunks.
# get-command-invocation returns at most 24,000 characters, so the archive is read piece by piece.
# GSM8K per-question samples (samples_*.jsonl) stay on the instance: they are most of the size, and the scores are in the gsm8k logs.
# AIPerf inputs (inputs.json) and per-request records (profile_export.jsonl) stay too: the summaries in profile_export_aiperf.* hold every reported number.
set -euo pipefail
cd "$(dirname "$0")"
out=$1; mkdir -p "$out"; tmp=$(mktemp)
n=$(./ssm.sh 300 "cd /home/ubuntu/hf-cache/results && tar czf - --exclude='samples_*.jsonl' --exclude='inputs.json' --exclude='profile_export.jsonl' lab02b | base64 -w0 > /home/ubuntu/lab02b.b64 && wc -c < /home/ubuntu/lab02b.b64" | sed -n 2p)
echo "archive: $n base64 bytes"
for ((off=0; off<n; off+=20000)); do
  ./ssm.sh 60 "tail -c +$((off+1)) /home/ubuntu/lab02b.b64 | head -c 20000" | sed -n 2p | tr -d '\n\t ' >> "$tmp"
done
[ "$(wc -c < "$tmp")" -eq "$n" ] || { echo "size mismatch: got $(wc -c < "$tmp"), want $n"; exit 1; }
base64 -d "$tmp" | tar xzf - -C "$out" && rm "$tmp" && ls "$out/lab02b"
