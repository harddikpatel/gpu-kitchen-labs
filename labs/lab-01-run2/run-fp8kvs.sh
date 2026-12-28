# Phase 4: FP8 KV cache with scales computed at startup (quality only, no load ramp).
source /home/ubuntu/run2/lib.sh
restart fp8kvs Qwen/Qwen2.5-7B-Instruct --kv-cache-dtype fp8 --calculate-kv-scales
grep -iE "calculate|kv_scale|scaling factor" $R/start-fp8kvs.log | cut -c1-300 | head -5
docker ps -q -f name=vllm | grep -q . || { echo "SERVER FAILED:"; grep -iE "error|unrecognized" $R/start-fp8kvs.log | tail -3 | cut -c1-300; exit 0; }
sampler_start; quality; sampler_stop
docker rm -f vllm >/dev/null
echo "## phase fp8kvs done"
