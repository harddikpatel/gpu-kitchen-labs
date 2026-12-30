# Sourced on the instance by the run-*.sh scripts.
# Lab 2b: same engines, images and client as lab 2.
R=/home/ubuntu/hf-cache/results/lab02b
mkdir -p $R
# Both images pinned by digest as well, because a tag can be moved to another image.
VLLM_IMAGE=vllm/vllm-openai:v0.35.0-x86_64@sha256:2bc6605febd23ee04e059289f098f85346c403fb43c674df16279ed1aeb7d9ff
SGLANG_IMAGE=lmsysorg/sglang:v1.0.1@sha256:a5e89fd879e37fe08dedf8f764c3a9af54a018350b5e316b73f4dea3942f1850
export HF_HOME=/home/ubuntu/hf-cache

# Both engines listen on 127.0.0.1:8000 only, so the same client and checks work for both.
start_vllm() {  # start_vllm <tag> <model> <extra server flags...>
  ENGINE=vllm; TAG=$1; MODEL=$2; shift 2; docker rm -f engine >/dev/null 2>&1
  docker run -d --name engine --gpus all --ipc=host -p 127.0.0.1:8000:8000 \
    -v /home/ubuntu/hf-cache:/root/.cache/huggingface \
    $VLLM_IMAGE --model "$MODEL" --max-model-len 8192 --gpu-memory-utilization 0.90 "$@" >/dev/null
  wait_ready "Application startup complete"
  grep -E "GPU KV cache size|Maximum concurrency|modeling backend|Resolved architecture" $R/start-$TAG.log | sed 's/.*INFO [0-9-]* [0-9:]* //'
}

start_sglang() {  # start_sglang <tag> <model> <extra server flags...>
  # --mem-fraction-static covers weights and the KV pool. In lab 2, 0.82 gave 66,853 tokens, 7% below
  # vLLM's 71,680; set MEM_FRACTION to change it. Check max_total_num_tokens in the start log and note it.
  ENGINE=sglang; TAG=$1; MODEL=$2; shift 2; docker rm -f engine >/dev/null 2>&1
  docker run -d --name engine --gpus all --ipc=host --network host \
    -v /home/ubuntu/hf-cache:/root/.cache/huggingface \
    $SGLANG_IMAGE python3 -m sglang.launch_server --model-path "$MODEL" --host 127.0.0.1 --port 8000 \
    --context-length 8192 --mem-fraction-static ${MEM_FRACTION:-0.82} --enable-metrics "$@" >/dev/null
  wait_ready "fired up and ready to roll"
  grep -oE "max_total_num_tokens=[0-9]+" $R/start-$TAG.log | head -1
}

wait_ready() {
  for i in $(seq 1 240); do
    docker logs engine 2>&1 | grep -q "$1" && break
    docker ps -q -f name=engine | grep -q . || break
    sleep 5
  done
  docker logs engine > $R/start-$TAG.log 2>&1
  docker ps -q -f name=engine | grep -q . || { echo "SERVER FAILED $TAG:"; grep -iE "error" $R/start-$TAG.log | tail -3 | cut -c1-300; exit 1; }
  echo "READY $TAG after $((i*5))s"
}

sampler_start() {  # one CSV row every 2 s: server queue, KV use, GPU
  if [ $ENGINE = vllm ]; then
    P='^vllm:(num_requests_running|num_requests_waiting|kv_cache_usage_perc)\{'; RUN=num_requests_running; WAI=num_requests_waiting; KV=kv_cache_usage_perc
  else
    P='^sglang:(num_running_reqs|num_queue_reqs|token_usage)\{'; RUN=num_running_reqs; WAI=num_queue_reqs; KV=token_usage
  fi
  echo "t,running,waiting,kv_perc,gpu_util,mem_mib,power_w" > $R/samples-$TAG.csv
  ( while :; do
      m=$(curl -s localhost:8000/metrics | grep -E "$P")
      g=$(nvidia-smi --query-gpu=utilization.gpu,memory.used,power.draw --format=csv,noheader,nounits | tr -d ' ')
      run=$(echo "$m" | awk -v k=":$RUN{" 'index($0,k){print $2}')
      wai=$(echo "$m" | awk -v k=":$WAI{" 'index($0,k){print $2}')
      kv=$(echo "$m" | awk -v k=":$KV{" 'index($0,k){print $2}')
      echo "$(date +%s),${run:-},${wai:-},${kv:-},$g" >> $R/samples-$TAG.csv
      sleep 2
    done ) &
  SAMPLER=$!
  echo "t,label" > $R/marks-$TAG.csv
}
sampler_stop() { kill $SAMPLER 2>/dev/null; wait $SAMPLER 2>/dev/null; }
mark() { echo "$(date +%s),$1" >> $R/marks-$TAG.csv; }

bench() {  # bench <name> <aiperf flags...>; prints one summary line
  name=$1; shift; mark "start $name"
  /home/ubuntu/aiperf/bin/aiperf profile -m "$MODEL" -u http://localhost:8000 --endpoint-type chat --streaming \
    --extra-inputs ignore_eos:true --random-seed 1234 --ui-type none --artifact-dir $R/aiperf/$name "$@" \
    > $R/$name.log 2>&1 || { echo "$name FAILED"; tail -5 $R/$name.log; mark "end $name"; return; }
  mark "end $name"
  python3 - "$(find $R/aiperf/$name -name profile_export_aiperf.json | head -1)" $name <<'PY'
import json,sys
d=json.load(open(sys.argv[1])); g=lambda m,k: d.get(m,{}).get(k, float('nan'))
print(f"{sys.argv[2]:<22} ok={g('request_count','avg'):.0f} err={g('error_request_count','avg') if 'error_request_count' in d else 0} "
      f"out_tok/s={g('output_token_throughput','avg'):.0f} TTFT p50/p95={g('time_to_first_token','p50'):.0f}/{g('time_to_first_token','p95'):.0f} ms "
      f"ITL p50/p95={g('inter_token_latency','p50'):.1f}/{g('inter_token_latency','p95'):.1f} ms")
PY
}

ramp() {  # 1,024 tokens in, 128 out; c = 1, 4, 16, 64, 128; 15 s idle between steps
  for p in 1:8 4:24 16:96 64:256 128:512; do
    c=${p%:*}; bench $TAG-c$c --isl 1024 --isl-stddev 0 --osl 128 --osl-stddev 0 --concurrency $c --request-count ${p#*:}
    sleep 15
  done
}

prefix() {  # 2,000-token system prompt shared by every request, 200-token question, 128 out
  for p in 16:200 64:256; do
    c=${p%:*}; bench $TAG-prefix-c$c --shared-system-prompt-length 2000 --isl 200 --isl-stddev 0 --osl 128 --osl-stddev 0 \
      --concurrency $c --request-count ${p#*:}
    sleep 15
  done
}

quality() {  # 30 own prompts, then GSM8K (250 questions) with lm-eval
  mark "start quality"
  python3 /home/ubuntu/lab02b/quality.py "$MODEL" /home/ubuntu/lab02b/prompts.jsonl $R/quality-$TAG.jsonl
  mark "start gsm8k"
  /home/ubuntu/lmeval/bin/lm_eval --model local-chat-completions \
    --model_args model=$MODEL,base_url=http://localhost:8000/v1/chat/completions,num_concurrent=16,max_retries=3,tokenized_requests=False \
    --tasks gsm8k --apply_chat_template --limit 250 --seed 1234 \
    --output_path $R/gsm8k-$TAG --log_samples > $R/gsm8k-$TAG.log 2>&1 || echo "gsm8k FAILED: $(tail -3 $R/gsm8k-$TAG.log)"
  mark "end gsm8k"
  grep -E "exact_match" $R/gsm8k-$TAG.log | head -4
}

ramp_load() {  # the three loaded steps of the lab 2 ramp: c = 16, 64, 128
  for p in 16:96 64:256 128:512; do
    c=${p%:*}; bench $TAG-c$c --isl 1024 --isl-stddev 0 --osl 128 --osl-stddev 0 --concurrency $c --request-count ${p#*:}
    sleep 15
  done
}
