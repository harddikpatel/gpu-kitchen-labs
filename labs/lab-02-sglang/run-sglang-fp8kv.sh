# Phase 5: SGLang, BF16 with an FP8 (e4m3) KV cache and no scales, quality only.
# vLLM v0.35 and v0.36 lose GSM8K with an FP8 KV cache on this model (lab 1b); this checks a second engine.
source /home/ubuntu/lab02/lib.sh
start_sglang sglang-fp8kv Qwen/Qwen2.5-7B-Instruct --kv-cache-dtype fp8_e4m3
sampler_start; sleep 10; quality; sampler_stop
docker rm -f engine >/dev/null
echo "## phase sglang-fp8kv done"
