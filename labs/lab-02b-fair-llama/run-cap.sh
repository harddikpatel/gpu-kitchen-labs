# Phase 1: both engines capped at 48 requests at once, BF16 Qwen, ramp c = 16, 64, 128.
# 48 x 1,152 tokens = 55,296, below both KV pools, so the batch size is the same on both
# and the remaining difference is the engine (scheduler and kernels).
source /home/ubuntu/lab02b/lib.sh
start_vllm vllm-cap48 Qwen/Qwen2.5-7B-Instruct --max-num-seqs 48
sampler_start; sleep 10; ramp_load; sampler_stop
start_sglang sglang-cap48 Qwen/Qwen2.5-7B-Instruct --max-running-requests 48
sampler_start; sleep 10; ramp_load; sampler_stop
docker rm -f engine >/dev/null
echo "## phase cap done"
