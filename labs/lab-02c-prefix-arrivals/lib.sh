# Sourced on the instance by the run-*.sh scripts.
# Lab 2c: same engines, images, model and client as lab 2; only the arrival of requests changes.
R=/home/ubuntu/hf-cache/results/lab02c
mkdir -p $R
# Both images pinned by digest as well, because a tag can be moved to another image.
VLLM_IMAGE=vllm/vllm-openai:v0.35.0-x86_64@sha256:2bc6605febd23ee04e059289f098f85346c403fb43c674df16279ed1aeb7d9ff
SGLANG_IMAGE=lmsysorg/sglang:v1.0.1@sha256:a5e89fd879e37fe08dedf8f764c3a9af54a018350b5e316b73f4dea3942f1850
MODEL=Qwen/Qwen2.5-7B-Instruct
export HF_HOME=/home/ubuntu/hf-cache

# Both engines listen on 127.0.0.1:8000 only, so the same client and checks work for both.
# VLLM_SERVER_DEV_MODE=1 turns on POST /reset_prefix_cache. It also turns on other dev routes,
# which is acceptable here only because the port is bound to 127.0.0.1 and the instance has no inbound rules.
start_vllm() {  # start_vllm <tag> <extra server flags...>
  ENGINE=vllm; TAG=$1; shift; docker rm -f engine >/dev/null 2>&1
  docker run -d --name engine --gpus all --ipc=host -p 127.0.0.1:8000:8000 -e VLLM_SERVER_DEV_MODE=1 \
    -v /home/ubuntu/hf-cache:/root/.cache/huggingface \
    $VLLM_IMAGE --model "$MODEL" --max-model-len 8192 --gpu-memory-utilization 0.90 "$@" >/dev/null
  wait_ready "Application startup complete"
  grep -E "GPU KV cache size|Maximum concurrency" $R/start-$TAG.log | sed 's/.*INFO [0-9-]* [0-9:]* //'
}

start_sglang() {  # start_sglang <tag> <extra server flags...>; same 0.82 memory fraction as lab 2
  ENGINE=sglang; TAG=$1; shift; docker rm -f engine >/dev/null 2>&1
  docker run -d --name engine --gpus all --ipc=host --network host \
    -v /home/ubuntu/hf-cache:/root/.cache/huggingface \
    $SGLANG_IMAGE python3 -m sglang.launch_server --model-path "$MODEL" --host 127.0.0.1 --port 8000 \
    --context-length 8192 --mem-fraction-static 0.82 --enable-metrics "$@" >/dev/null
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

# Empty the prefix cache, so every case starts cold. Every case uses the same seed and so the same
# shared prompt: without this, a case would start with the cache the case before it left behind.
# Both engines refuse while requests are still running, so retry a few times.
flush() {
  for t in 1 2 3 4 5; do
    if [ $ENGINE = vllm ]; then
      curl -s -X POST localhost:8000/reset_prefix_cache | grep -q '"success": *true' && return 0
    else
      [ "$(curl -s -o /dev/null -w '%{http_code}' -X POST localhost:8000/flush_cache)" = 200 ] && return 0
    fi
    sleep 3
  done
  echo "FLUSH FAILED $TAG"; exit 1
}

# Prompt tokens looked up in the prefix cache, and how many of them were found there.
# vLLM: vllm:prefix_cache_queries and vllm:prefix_cache_hits.
# SGLang: sglang:prompt_tokens_total and sglang:cached_tokens_total (summed over cache_source).
cache_counters() {
  if [ $ENGINE = vllm ]; then Q='^vllm:prefix_cache_queries(_total)?\{'; H='^vllm:prefix_cache_hits(_total)?\{'
  else Q='^sglang:prompt_tokens_total\{'; H='^sglang:cached_tokens_total\{'; fi
  m=$(curl -s localhost:8000/metrics)
  echo "$(echo "$m" | grep -E "$Q" | awk '{s+=$2} END{printf "%.0f", s}') $(echo "$m" | grep -E "$H" | awk '{s+=$2} END{printf "%.0f", s}')"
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
  [ -f $R/marks-$TAG.csv ] || echo "t,label" > $R/marks-$TAG.csv
}
sampler_stop() { kill $SAMPLER 2>/dev/null; wait $SAMPLER 2>/dev/null; }
mark() { echo "$(date +%s),$1" >> $R/marks-$TAG.csv; }

# bench <name> <aiperf load flags...>: the lab 2 prefix load (2,000-token shared system prompt,
# 200-token question, 128 out) with the given arrival flags. Prints one summary line and
# appends the cache counter change for the run to cache.csv (a primer request is included in it).
bench() {
  name=$1; shift
  [ -f $R/cache.csv ] || echo "name,prompt_tokens,cached_tokens" > $R/cache.csv
  read q0 h0 <<< "$(cache_counters)"; mark "start $name"
  /home/ubuntu/aiperf/bin/aiperf profile -m "$MODEL" -u http://localhost:8000 --endpoint-type chat --streaming \
    --extra-inputs ignore_eos:true --random-seed 1234 --ui-type none --artifact-dir $R/aiperf/$name \
    --shared-system-prompt-length 2000 --isl 200 --isl-stddev 0 --osl 128 --osl-stddev 0 "$@" \
    > $R/$name.log 2>&1 || { echo "$name FAILED"; tail -5 $R/$name.log; mark "end $name"; return; }
  mark "end $name"; read q1 h1 <<< "$(cache_counters)"
  echo "$name,$((q1-q0)),$((h1-h0))" >> $R/cache.csv
  python3 - "$(find $R/aiperf/$name -name profile_export_aiperf.json | head -1)" $name $((q1-q0)) $((h1-h0)) <<'PY'
import json,sys
d=json.load(open(sys.argv[1])); g=lambda m,k: d.get(m,{}).get(k, float('nan'))
q,h=int(sys.argv[3]),int(sys.argv[4])
print(f"{sys.argv[2]:<26} ok={g('request_count','avg'):.0f} out_tok/s={g('output_token_throughput','avg'):.0f} "
      f"TTFT p50/p95={g('time_to_first_token','p50'):.0f}/{g('time_to_first_token','p95'):.0f} ms "
      f"ITL p50={g('inter_token_latency','p50'):.1f} ms cache hit={100*h/q if q else float('nan'):.1f}%")
PY
}

# The three arrival cases at c=16 and c=64 (same request counts as lab 2), each from a cold cache:
# burst  = all c requests at once, as in lab 2
# primer = one request first and finished, then the burst (AIPerf warm-up phase)
# rate   = spaced arrivals at a constant 2 and 4 requests per second, at most 64 at once
cases() {
  for p in 16:200 64:256; do
    c=${p%:*}; n=${p#*:}
    flush; bench $TAG-burst-c$c --concurrency $c --request-count $n; sleep 15
    flush; bench $TAG-primer-c$c --concurrency $c --request-count $n --warmup-request-count 1 --warmup-concurrency 1; sleep 15
  done
  for r in 2 4; do
    flush; bench $TAG-rate$r --request-rate $r --arrival-pattern constant --concurrency 64 --request-count 256; sleep 15
  done
}
