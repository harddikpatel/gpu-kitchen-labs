# Phase 1: vLLM, prefix caching on (the default), the three arrival cases at c=16 and c=64.
source /home/ubuntu/lab02c/lib.sh
start_vllm vllm
sampler_start; sleep 10; cases; sampler_stop
docker rm -f engine >/dev/null
echo "## phase vllm done"
