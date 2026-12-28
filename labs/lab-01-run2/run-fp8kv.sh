# Phase 3: BF16 weights with an FP8 KV cache.
source /home/ubuntu/run2/lib.sh
restart fp8kv Qwen/Qwen2.5-7B-Instruct --kv-cache-dtype fp8
sampler_start; sleep 10; ramp; quality; sleep 10; sampler_stop
docker rm -f vllm >/dev/null
echo "## phase fp8kv done"
