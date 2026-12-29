# Phase 1: vLLM, BF16. Ramp, shared-prefix test, quality; then the prefix test with the cache off.
source /home/ubuntu/lab02/lib.sh
start_vllm vllm-bf16 Qwen/Qwen2.5-7B-Instruct
sampler_start; sleep 10; ramp; prefix; quality; sampler_stop
start_vllm vllm-bf16-nocache Qwen/Qwen2.5-7B-Instruct --no-enable-prefix-caching
sampler_start; sleep 10; prefix; sampler_stop
docker rm -f engine >/dev/null
echo "## phase vllm done"
