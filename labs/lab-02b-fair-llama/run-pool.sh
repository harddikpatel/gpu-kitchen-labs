# Phase 2: SGLang with a KV pool close to vLLM's 71,680 tokens, no cap, ramp c = 16, 64, 128.
# 0.835 adds about 0.3 GiB (about 6,000 tokens) to lab 2's 0.82. The start log shows the pool;
# if it is more than 3% off 71,680, note it next to the results.
source /home/ubuntu/lab02b/lib.sh
MEM_FRACTION=0.835 start_sglang sglang-pool Qwen/Qwen2.5-7B-Instruct
sampler_start; sleep 10; ramp_load; sampler_stop
docker rm -f engine >/dev/null
echo "## phase pool done"
