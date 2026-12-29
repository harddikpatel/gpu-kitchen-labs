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
# k_scale = largest key / 448. A layer with k_scale above 1 has keys that scale 1.0 clips.
/home/ubuntu/llmc/bin/python - /home/ubuntu/hf-cache/Qwen2.5-7B-Instruct-FP8-KV > $R/kv-scales.csv <<'PY2'
import glob, re, sys
from safetensors import safe_open
rows = {}
for f in glob.glob(sys.argv[1] + "/*.safetensors"):
    with safe_open(f, "pt") as t:
        for k in t.keys():
            m = re.search(r"layers\.(\d+)\..*\.(k_scale|v_scale)$", k)
            if m:
                rows.setdefault(int(m[1]), {})[m[2]] = t.get_tensor(k).float().max().item()
print("layer,k_scale,v_scale")
for l in sorted(rows):
    print(f"{l},{rows[l].get('k_scale', float('nan')):.4f},{rows[l].get('v_scale', float('nan')):.4f}")
PY2
echo "top k_scale layers (layer,k_scale,v_scale):"; tail -n +2 $R/kv-scales.csv | sort -t, -k2 -g -r | head -4
echo "layers with k_scale > 1: $(awk -F, 'NR>1 && $2>1' $R/kv-scales.csv | wc -l) of $(($(wc -l < $R/kv-scales.csv)-1))"
echo "## phase calib done"
