# Phase 6: FP8 KV cache with the scales from phase 5 (weights stay BF16).
source /home/ubuntu/lab01b/lib.sh
restart fp8kv-cal /root/.cache/huggingface/Qwen2.5-7B-Instruct-FP8-KV --kv-cache-dtype fp8
docker ps -q -f name=vllm | grep -q . || { echo "SERVER FAILED:"; grep -iE "error" $R/start-fp8kv-cal.log | tail -3 | cut -c1-300; exit 0; }
sampler_start; sleep 10; ramp; quality; sleep 10; sampler_stop
echo "## phase fp8kv-cal done"
