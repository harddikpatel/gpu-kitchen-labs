# Sourced on the instance by the run-*.sh scripts.
R=/home/ubuntu/hf-cache/results/lab01b
mkdir -p $R
VLLM_TAG=v0.35.0-x86_64
# Pinned by digest as well, because a tag can be moved to another image.
VLLM_DIGEST=sha256:2bc6605febd23ee04e059289f098f85346c403fb43c674df16279ed1aeb7d9ff
MODEL=Qwen/Qwen2.5-7B-Instruct

restart() {  # restart <tag> <model> <extra server flags...>
  TAG=$1; MODEL=$2; shift 2; docker rm -f vllm >/dev/null 2>&1
  docker run -d --name vllm --gpus all --ipc=host -p 127.0.0.1:8000:8000 \
    -v /home/ubuntu/hf-cache:/root/.cache/huggingface \
    vllm/vllm-openai:$VLLM_TAG@$VLLM_DIGEST --model "$MODEL" --max-model-len 8192 --gpu-memory-utilization 0.90 "$@" >/dev/null
  for i in $(seq 1 180); do
    docker logs vllm 2>&1 | grep -q "Application startup complete" && break
    docker ps -q -f name=vllm | grep -q . || break
    sleep 5
  done
  docker logs vllm > $R/start-$TAG.log 2>&1
  echo "READY $TAG after $((i*5))s"
  grep -E "GPU KV cache size|fit within|Maximum concurrency" $R/start-$TAG.log | sed 's/.*INFO [0-9-]* [0-9:]* //'
}

sampler_start() {  # one CSV row every 2 s: server queue, KV use, GPU
  echo "t,running,waiting,kv_perc,gpu_util,mem_mib,power_w" > $R/samples-$TAG.csv
  ( while :; do
      m=$(curl -s localhost:8000/metrics | grep -E '^vllm:(num_requests_running|num_requests_waiting|kv_cache_usage_perc)\{')
      g=$(nvidia-smi --query-gpu=utilization.gpu,memory.used,power.draw --format=csv,noheader,nounits | tr -d ' ')
      run=$(echo "$m" | awk '/num_requests_running/{print $2}')
      wai=$(echo "$m" | awk '/num_requests_waiting/{print $2}')
      kv=$(echo "$m" | awk '/kv_cache_usage_perc/{print $2}')
      echo "$(date +%s),${run:-},${wai:-},${kv:-},$g" >> $R/samples-$TAG.csv
      sleep 2
    done ) &
  SAMPLER=$!
  echo "t,label" > $R/marks-$TAG.csv
}
sampler_stop() { kill $SAMPLER 2>/dev/null; wait $SAMPLER 2>/dev/null; }
mark() { echo "$(date +%s),$1" >> $R/marks-$TAG.csv; }

bench() {  # bench <name> <extra flags...>; prints one summary line
  name=$1; shift; mark "start $name"
  docker exec vllm vllm bench serve --backend vllm --host localhost --port 8000 \
    --model "$MODEL" --dataset-name random --percentile-metrics ttft,tpot,itl --metric-percentiles 50,99 \
    --save-result --result-dir /root/.cache/huggingface/results/lab01b --result-filename $name.json "$@" \
    > $R/$name.log 2>&1 || { echo "$name FAILED"; tail -5 $R/$name.log; mark "end $name"; return; }
  mark "end $name"
  python3 - $R/$name.json $name <<'PY'
import json,sys
d=json.load(open(sys.argv[1])); g=lambda k: d.get(k, float('nan'))
print(f"{sys.argv[2]:<16} ok={g('completed')}/{g('num_prompts')} out_tok/s={g('output_throughput'):.0f} "
      f"TTFT p50/p99={g('median_ttft_ms'):.0f}/{g('p99_ttft_ms'):.0f} ms TPOT p50/p99={g('median_tpot_ms'):.1f}/{g('p99_tpot_ms'):.1f} ms")
PY
}

ramp() {  # load ramp 1 -> 4 -> 16 -> 64 -> 128 -> 256, 15 s idle between steps
  for p in 1:8 4:24 16:96 64:256 128:512 256:1024; do
    c=${p%:*}; bench $TAG-c$c --random-input-len 1024 --random-output-len 128 --num-prompts ${p#*:} --max-concurrency $c
    sleep 15
  done
}

quality() {  # 30 own prompts, then GSM8K (250 questions) with lm-eval
  mark "start quality"
  python3 /home/ubuntu/lab01b/quality.py "$MODEL" /home/ubuntu/lab01b/prompts.jsonl $R/quality-$TAG.jsonl
  mark "start gsm8k"
  /home/ubuntu/lmeval/bin/lm_eval --model local-chat-completions \
    --model_args model=$MODEL,base_url=http://localhost:8000/v1/chat/completions,num_concurrent=16,max_retries=3,tokenized_requests=False \
    --tasks gsm8k --apply_chat_template --limit 250 --seed 1234 \
    --output_path $R/gsm8k-$TAG --log_samples > $R/gsm8k-$TAG.log 2>&1 || echo "gsm8k FAILED: $(tail -3 $R/gsm8k-$TAG.log)"
  mark "end gsm8k"
  grep -E "exact_match" $R/gsm8k-$TAG.log | head -4
}
