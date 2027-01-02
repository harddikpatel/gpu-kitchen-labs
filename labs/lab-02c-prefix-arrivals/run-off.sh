# Phase 4 (optional): prefix cache off on both engines, burst at c=64. Repeats lab 2's control runs
# on the same box and day, so the "off" numbers sit next to the new ones. No flush: there is no cache.
source /home/ubuntu/lab02c/lib.sh
start_vllm vllm-off --no-enable-prefix-caching
sampler_start; sleep 10; bench $TAG-burst-c64 --concurrency 64 --request-count 256; sampler_stop
start_sglang sglang-off --disable-radix-cache
sampler_start; sleep 10; bench $TAG-burst-c64 --concurrency 64 --request-count 256; sampler_stop
docker rm -f engine >/dev/null
echo "## phase off done"
