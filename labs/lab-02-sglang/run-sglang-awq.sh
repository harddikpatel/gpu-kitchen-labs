# Phase 4: SGLang, AWQ 4-bit weights (awq_marlin; plain awq is removed on NVIDIA GPUs), ramp only.
source /home/ubuntu/lab02/lib.sh
start_sglang sglang-awq Qwen/Qwen2.5-7B-Instruct-AWQ --quantization awq_marlin
sampler_start; sleep 10; ramp; sampler_stop
docker rm -f engine >/dev/null
echo "## phase sglang-awq done"
