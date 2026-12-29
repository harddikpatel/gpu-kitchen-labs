# Phase: FP8 KV cache in e5m2 without scales, quality only. e5m2 reaches about 57,344 (e4m3: 448)
# but keeps fewer digits. If GSM8K recovers here, the e4m3 drop was clipping of large values.
source /home/ubuntu/lab01b/lib.sh
restart fp8kv-e5m2 Qwen/Qwen2.5-7B-Instruct --kv-cache-dtype fp8_e5m2
docker ps -q -f name=vllm | grep -q . || { echo "SERVER FAILED:"; grep -iE "error" $R/start-fp8kv-e5m2.log | tail -3 | cut -c1-300; exit 0; }
sampler_start; quality; sampler_stop
docker rm -f vllm >/dev/null
echo "## phase fp8kv-e5m2 done"
