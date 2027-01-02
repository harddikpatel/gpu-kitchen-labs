# Phase 3: SGLang with --enable-mixed-chunk (as vLLM mixes prefill chunks with decodes),
# burst and primer at c=64 only. With the primer, the cache is warm, so what is left is the scheduler.
source /home/ubuntu/lab02c/lib.sh
start_sglang sglang-mixed --enable-mixed-chunk
sampler_start; sleep 10
flush; bench $TAG-burst-c64 --concurrency 64 --request-count 256; sleep 15
flush; bench $TAG-primer-c64 --concurrency 64 --request-count 256 --warmup-request-count 1 --warmup-concurrency 1
sampler_stop; docker rm -f engine >/dev/null
echo "## phase mixed done"
