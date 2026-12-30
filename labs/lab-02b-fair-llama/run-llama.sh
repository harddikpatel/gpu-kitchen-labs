# Phase 3: Llama 3.1 8B on vLLM, BF16. Full ramp, quality; then an FP8 KV cache, quality only.
# 8 KV heads and 32 layers: 2 x 32 x 8 x 128 x 2 = 131,072 bytes per token, 2.3x Qwen2.5-7B's 57,344.
# LLAMA_MODEL defaults to an ungated copy of the Meta weights (Llama 3.1 Community License), so no Hugging Face
# token is needed. LLAMA_REV pins the copy to one commit, since a copy can change.
source /home/ubuntu/lab02b/lib.sh
L=${LLAMA_MODEL:-unsloth/Llama-3.1-8B-Instruct}
REV=${LLAMA_REV:-4699cc75b550f9c6f3173fb80f4703b62d946aa5}
start_vllm llama-bf16 $L --revision $REV
sampler_start; sleep 10; ramp; quality; sampler_stop
start_vllm llama-fp8kv $L --revision $REV --kv-cache-dtype fp8
sampler_start; sleep 10; quality; sampler_stop
docker rm -f engine >/dev/null
echo "## phase llama done"
