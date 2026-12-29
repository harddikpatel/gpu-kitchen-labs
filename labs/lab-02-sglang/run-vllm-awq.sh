# Phase 2: vLLM, AWQ 4-bit weights (Marlin kernel), ramp only.
source /home/ubuntu/lab02/lib.sh
start_vllm vllm-awq Qwen/Qwen2.5-7B-Instruct-AWQ
sampler_start; sleep 10; ramp; sampler_stop
docker rm -f engine >/dev/null
echo "## phase vllm-awq done"
