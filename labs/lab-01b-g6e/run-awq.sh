# Phase 2: AWQ 4-bit weights, same load and the same quality checks.
source /home/ubuntu/lab01b/lib.sh
restart awq Qwen/Qwen2.5-7B-Instruct-AWQ
sampler_start; sleep 10; ramp; quality; sleep 10; sampler_stop
echo "## phase awq done"
