# Phase 3: SGLang, BF16. Ramp, shared-prefix test, quality; then the prefix test with RadixAttention off.
source /home/ubuntu/lab02/lib.sh
start_sglang sglang-bf16 Qwen/Qwen2.5-7B-Instruct
sampler_start; sleep 10; ramp; prefix; quality; sampler_stop
start_sglang sglang-bf16-nocache Qwen/Qwen2.5-7B-Instruct --disable-radix-cache
sampler_start; sleep 10; prefix; sampler_stop
docker rm -f engine >/dev/null
echo "## phase sglang done"
