# Phase 7: control. FP8 KV cache without scales (all 1.0), as in lab 1, quality only.
source /home/ubuntu/lab01b/lib.sh
restart fp8kv Qwen/Qwen2.5-7B-Instruct --kv-cache-dtype fp8
sampler_start; quality; sampler_stop
docker rm -f vllm >/dev/null
echo "## phase fp8kv done"
