# Phase 0: install AIPerf in its own venv (same version as lab 2) and pull both images. The first engine start downloads the model.
source /home/ubuntu/lab02c/lib.sh
python3 -m venv /home/ubuntu/aiperf && /home/ubuntu/aiperf/bin/pip install -q "aiperf==0.15.0" && echo "aiperf ready"
/home/ubuntu/aiperf/bin/pip freeze > $R/aiperf-freeze.txt
docker pull -q $VLLM_IMAGE && docker pull -q $SGLANG_IMAGE
echo "## phase setup done"
