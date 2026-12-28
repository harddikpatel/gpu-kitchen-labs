# panel.sh <seconds> [tag]: live view for the video. Server queue and KV cache next to GPU use, every 2 s.
end=$(( $(date +%s) + ${1:-60} )); TAG=${2:-bf16}; R=/home/ubuntu/hf-cache/results/run2
bar() { n=$(( $1 / 4 )); printf '%*s' "$n" '' | tr ' ' '#'; printf '%*s' $(( 25 - n )) '' | tr ' ' '.'; }
while [ "$(date +%s)" -lt "$end" ]; do
  m=$(curl -s localhost:8000/metrics)
  run=$(echo "$m" | awk '/^vllm:num_requests_running\{/{printf "%d", $2}')
  wai=$(echo "$m" | awk '/^vllm:num_requests_waiting\{/{printf "%d", $2}')
  kv=$(echo "$m" | awk '/^vllm:kv_cache_usage_perc\{/{printf "%d", $2*100}')
  IFS=, read -r gu mem pw <<< "$(nvidia-smi --query-gpu=utilization.gpu,memory.used,power.draw --format=csv,noheader,nounits | tr -d ' ')"
  step=$(grep start "$R/marks-$TAG.csv" | tail -1 | sed 's/.*-c/c=/')
  clear
  printf '\n  vLLM on one NVIDIA L4, model %s, load step %s at once\n\n' "$TAG" "${step#c=}"
  printf '  Requests running   %4s\n' "$run"
  printf '  Requests waiting   %4s\n\n' "$wai"
  printf '  KV cache used      %4s %%  [%s]\n' "$kv" "$(bar ${kv:-0})"
  printf '  GPU utilization    %4s %%  [%s]\n\n' "$gu" "$(bar ${gu:-0})"
  printf '  GPU memory     %8s MiB    power %s W\n' "$mem" "${pw%.*}"
  sleep 2
done
