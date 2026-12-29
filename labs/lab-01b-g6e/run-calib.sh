# Phase 5: compute FP8 KV cache scales for the BF16 model with llm-compressor (GPU must be free).
source /home/ubuntu/lab01b/lib.sh
docker rm -f vllm >/dev/null 2>&1
python3 -m venv /home/ubuntu/llmc && /home/ubuntu/llmc/bin/pip install -q "llmcompressor==0.16.0" && echo "llm-compressor ready"
/home/ubuntu/llmc/bin/pip freeze > $R/llmc-freeze.txt
mark "start calib"
HF_HOME=/home/ubuntu/hf-cache /home/ubuntu/llmc/bin/python /home/ubuntu/lab01b/calib.py \
  Qwen/Qwen2.5-7B-Instruct /home/ubuntu/hf-cache/Qwen2.5-7B-Instruct-FP8-KV > $R/calib.log 2>&1 \
  || { echo "calib FAILED: $(tail -3 $R/calib.log)"; exit 0; }
mark "end calib"
tail -3 $R/calib.log
grep -o '"kv_cache_scheme": {[^}]*}' /home/ubuntu/hf-cache/Qwen2.5-7B-Instruct-FP8-KV/config.json
echo "## phase calib done"
