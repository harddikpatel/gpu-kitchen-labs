# Phase 3: AWQ with at most 64 requests in a batch, to test the slowdown at c=128 from lab 1.
source /home/ubuntu/lab01b/lib.sh
restart awq-seq64 Qwen/Qwen2.5-7B-Instruct-AWQ --max-num-seqs 64
sampler_start; sleep 10
for p in 64:256 128:512; do
  c=${p%:*}; bench $TAG-c$c --random-input-len 1024 --random-output-len 128 --num-prompts ${p#*:} --max-concurrency $c
  sleep 15
done
sampler_stop
echo "## phase awq-seq64 done"
