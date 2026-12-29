# Phase 1: BF16 baseline. Also installs lm-eval once.
source /home/ubuntu/lab01b/lib.sh
python3 -m venv /home/ubuntu/lmeval && /home/ubuntu/lmeval/bin/pip install -q "lm-eval[api]==0.4.13" && echo "lm-eval ready"
# Keep the exact versions pip picked, so a later run can install the same set with -r.
/home/ubuntu/lmeval/bin/pip freeze > $R/lmeval-freeze.txt
restart bf16 Qwen/Qwen2.5-7B-Instruct
sampler_start; sleep 10; ramp; quality; sleep 10; sampler_stop
echo "## phase bf16 done"
