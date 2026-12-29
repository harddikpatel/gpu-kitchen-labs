# Phase 0: install lm-eval and AIPerf in their own venvs, pull both images.
source /home/ubuntu/lab02/lib.sh
python3 -m venv /home/ubuntu/lmeval && /home/ubuntu/lmeval/bin/pip install -q "lm-eval[api]==0.4.13" && echo "lm-eval ready"
python3 -m venv /home/ubuntu/aiperf && /home/ubuntu/aiperf/bin/pip install -q "aiperf==0.15.0" && echo "aiperf ready"
# Keep the exact versions pip picked, so a later run can install the same set with -r.
/home/ubuntu/lmeval/bin/pip freeze > $R/lmeval-freeze.txt
/home/ubuntu/aiperf/bin/pip freeze > $R/aiperf-freeze.txt
docker pull -q $VLLM_IMAGE && docker pull -q $SGLANG_IMAGE
echo "## phase setup done"
