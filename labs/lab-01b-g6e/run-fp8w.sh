# Phase 4: FP8 weights and activations (W8A8, dynamic activation scales).
source /home/ubuntu/lab01b/lib.sh
restart fp8w RedHatAI/Qwen2.5-7B-Instruct-FP8-dynamic
sampler_start; sleep 10; ramp; quality; sleep 10; sampler_stop
echo "## phase fp8w done"
