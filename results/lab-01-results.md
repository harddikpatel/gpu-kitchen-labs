# Lab 01 results: Qwen2.5-7B on one NVIDIA L4

Raw data is in [lab-01-7b/](lab-01-7b/): `summary.json` holds the benchmark results, and the `.txt` files are the server and benchmark logs.

## Setup

| Item | Value |
| ---- | ----- |
| Instance | `g6.xlarge`, on-demand, us-east-1b, 1x NVIDIA L4 (23,034 MiB, driver 595.91.07) |
| Price | 0.8048 USD/h on-demand. Spot wasn't tried because placement scores were 1 to 2 out of 10 |
| Engine | vLLM `v0.35.0-x86_64` |
| Model | `Qwen/Qwen2.5-7B-Instruct` (BF16), `--max-model-len 8192`, `--gpu-memory-utilization 0.90` |
| Benchmark | `vllm bench serve`, random dataset, 1,024 tokens in and 128 out unless noted |
| Session | About 54 min and about 0.72 USD. `terraform destroy` + `verify-clean.sh` came back CLEAN |

## KV cache: logged vs estimated

| Item | Estimate | Logged |
| ---- | -------- | ------ |
| Bytes per token | 2 x 28 x 4 x 128 x 2 = 57,344 | 3.83 GiB / 71,680 tokens = 57,344 (exact) |
| Weights + non-torch | 14.2 GiB | 14.46 GiB |
| Activations + CUDA graphs | 1.5 GiB | 1.04 + 0.46 = 1.50 GiB |
| KV cache | about 4.1 GiB, about 77,400 tokens | 3.83 GiB, 71,680 tokens (1,120 blocks of 64) |
| 4K requests at once | about 19 | 17.5 (log: 8.75x at 8,192) |

My estimate was 7% high. vLLM counted 14.46 GiB for weights + non-torch memory where I had 14.2, and after warmup it sized the pool at 3.83 GiB, below the 4.34 GiB it first reported as available.

## Benchmarks

TTFT is shown as p50 / p99 because the run recorded p50 and p99 (the template in the lab guide asks for p95). Cost uses the on-demand price of 0.8048 USD/h and counts output tokens only.

| Exp | Setting | OK | TTFT p50 / p99 (ms) | TPOT p50 (ms) | Output tok/s | Req/s | Cost per 1M tok (USD) |
| --- | ------- | -- | ------------------- | ------------- | ------------ | ----- | --------------------- |
| E1 | c=1 | 20/20 | 270 / 285 | 56.8 | 17 | 0.13 | 13.08 |
| E1 | c=4 | 40/40 | 312 / 1,201 | 59.0 | 63 | 0.49 | 3.56 |
| E1 | c=16 | 160/160 | 1,370 / 3,415 | 79.7 | 184 | 1.44 | 1.22 |
| E1 | c=64 | 256/256 | 2,322 / 17,596 | 202.6 | 276 | 2.16 | 0.81 |
| E2 | input 256, c=16 | 100/100 | 683 / 1,144 | 60.6 | 213 | 1.66 | 1.05 |
| E2 | input 4,096, c=16 | 100/100 | 3,023 / 16,954 | 187.8 | 74 | 0.58 | 3.02 |
| E3 | prefix cache on, c=16 | 100/100 | 1,349 / 2,340 | 68.4 | 188 | 1.47 | 1.19 |
| E3 | prefix cache off, c=16 | 100/100 | 1,609 / 4,182 | 81.5 | 159 | 1.24 | 1.40 |
| E4 | AWQ 4-bit, c=16 | 160/160 | 1,675 / 4,548 | 48.5 | 261 | 2.04 | 0.86 |
| E4 | AWQ 4-bit, c=64 | 256/256 | 1,314 / 11,016 | 53.1 | 568 | 4.44 | 0.39 |

E3 used a 512-token shared prefix plus 512 random tokens. With caching on, vLLM counted 111,232 prefix-cache hits out of 1,025,062 queries.

## E5: memory knobs (startup log only)

| `--max-model-len` | `--gpu-memory-utilization` | KV cache | Tokens | Max concurrency |
| ----------------- | -------------------------- | -------- | ------ | --------------- |
| 8,192 | 0.90 | 3.83 GiB | 71,680 | 8.75x at 8,192 |
| 4,096 | 0.80 | 1.59 GiB | 29,696 | 7.25x at 4,096 |
| 4,096 | 0.95 | 4.76 GiB | 89,088 | 21.75x at 4,096 |
| 8,192 (AWQ model) | 0.90 | 12.69 GiB | 237,568 | 29.00x at 8,192 |

The weights take the same space whatever the setting, so every extra GiB of the utilization budget goes to the KV cache: going from 0.80 to 0.95 adds 2.2 GiB and triples the tokens. `--max-model-len` only changes the concurrency figure; the pool stays the same size.

## Metrics under load (E1, c=64)

| Time into run | Running | Waiting | KV cache usage |
| ------------- | ------- | ------- | -------------- |
| 15 s | 19 | 45 | 29% |
| 30 s | 64 | 0 | 97% |
| 45 s | 60 | 0 | 92% |

`nvidia-smi dmon` showed SM utilization at 100% in every sample under load, with memory bandwidth between 50 and 100%.

## Findings

1. The per-token KV formula was exact for both models (0.5B and 7B), and the capacity estimates landed within about 7%.
2. Decode at batch 1 is memory bound: TPOT was 56.8 ms against a 51 ms memory floor (15.2 GB / 300 GB/s).
3. At concurrency 64, the requests needed 64 x 1,152 = 73,728 tokens, more than the 71,680-token pool. The KV cache reached 97%, requests queued, and TTFT p99 rose to 17.6 s, as the memory maths predicted.
4. GPU utilization read 100% at every load level, while `num_requests_waiting` and `kv_cache_usage_perc` showed the real pressure. Those two are the metrics to autoscale on.
5. Batching cut the cost per 1M output tokens 16 times, from 13.08 USD at c=1 to 0.81 USD at c=64.
6. Long prompts cost more: with 4,096 input tokens, TTFT p50 was 4.4 times higher and output throughput 2.9 times lower than with 256.
7. Prefix caching lowered TTFT p50 by 16% and raised throughput by 18% for traffic that shares a 512-token prefix.
8. AWQ 4-bit gave 3.3 times the KV room and twice the throughput at c=64 (0.39 USD per 1M tokens). A one-sentence answer looked fine, but I didn't run a proper quality eval.

## Questions this run answers

| Question | Answer from the run |
| -------- | ------------------- |
| How many 4K requests fit (7B BF16, one L4)? | 17.5 measured (71,680 / 4,096), about 19 estimated |
| What happens to TTFT and TPOT as concurrency rises? | E1: both rise, and TTFT climbs fastest once the KV cache is full and requests queue |
| Why is GPU utilization a poor scaling signal? | It reads 100% at both c=16 and c=64, while queue length and KV usage differ |
| What does prefix caching save? | E3: the prefill work for the shared prefix, which helps traffic with common system prompts |
| What does AWQ change? | Only the weights go to 4-bit. The KV cache stays 16-bit, so the memory freed from the weights becomes KV room (E4, E5) |

# Run 2: load up to 128, quality check, FP8 KV cache

Raw data is in [lab-01-run2/run2/](lab-01-run2/run2/) and the scripts are in [../labs/lab-01-run2/](../labs/lab-01-run2/). Same model, engine and benchmark as run 1. The load ramp ran c = 1, 4, 16, 64 and 128 with 8, 24, 96, 256 and 512 prompts.

## Setup

| Item | Value |
| ---- | ----- |
| Instance | `g6.xlarge` on spot, us-east-1a (placement score 9 out of 10), 0.6621 USD/h |
| Phases | bf16 (`Qwen2.5-7B-Instruct`), awq (`Qwen2.5-7B-Instruct-AWQ`), fp8kv (BF16 weights with `--kv-cache-dtype fp8`), fp8kvs (didn't start, see finding 7) |
| Sampler | A CSV row every 2 s with `num_requests_running`, `num_requests_waiting`, `kv_cache_usage_perc`, GPU use, memory and power |
| Quality | 30 of my own prompts at temperature 0 (23 checked by script, 7 read side by side), and GSM8K with 250 questions through lm-eval 0.4.13 (`local-chat-completions`, `--apply_chat_template`) |
| Session | About 1.7 h and about 1.1 USD. `terraform destroy` + `verify-clean.sh` came back CLEAN |

## KV cache per phase

| Phase | KV pool | Tokens | Max concurrency at 8,192 |
| ----- | ------- | ------ | ------------------------ |
| bf16 | 3.83 GiB | 71,680 | 8.75x |
| awq | 12.69 GiB | 237,568 | 29.00x |
| fp8kv | 3.12 GiB | 116,736 | 14.25x |

FP8 halves the bytes per token, but vLLM gave the pool 0.71 GiB less memory, so it held 1.63 times the tokens rather than twice as many.

## Load ramp

Cost uses the on-demand price of 0.8048 USD/h so it compares with run 1. On spot it would be 18% lower.

| Phase | Setting | OK | TTFT p50 / p99 (ms) | TPOT p50 (ms) | Output tok/s | Cost per 1M tok (USD) |
| ----- | ------- | -- | ------------------- | ------------- | ------------ | --------------------- |
| bf16 | c=1 | 8/8 | 267 / 268 | 56.8 | 17 | 13.06 |
| bf16 | c=4 | 24/24 | 509 / 1,114 | 59.7 | 62 | 3.60 |
| bf16 | c=16 | 96/96 | 1,568 / 2,628 | 79.2 | 185 | 1.21 |
| bf16 | c=64 | 256/256 | 2,281 / 17,085 | 199.9 | 281 | 0.80 |
| bf16 | c=128 | 512/512 | 30,112 / 44,637 | 204.7 | 284 | 0.79 |
| awq | c=1 | 8/8 | 309 / 312 | 19.1 | 47 | 4.78 |
| awq | c=4 | 24/24 | 501 / 1,221 | 21.3 | 151 | 1.48 |
| awq | c=16 | 96/96 | 1,790 / 2,974 | 44.6 | 307 | 0.73 |
| awq | c=64 | 256/256 | 2,011 / 10,918 | 120.6 | 438 | 0.51 |
| awq | c=128 | 512/512 | 3,397 / 41,619 | 443.2 | 280 | 0.80 |
| fp8kv | c=1 | 8/8 | 267 / 270 | 56.6 | 17 | 13.02 |
| fp8kv | c=4 | 24/24 | 508 / 1,108 | 59.3 | 63 | 3.57 |
| fp8kv | c=16 | 96/96 | 1,548 / 3,084 | 77.0 | 190 | 1.18 |
| fp8kv | c=64 | 256/256 | 1,933 / 9,035 | 132.7 | 410 | 0.55 |
| fp8kv | c=128 | 512/512 | 9,522 / 41,656 | 277.0 | 350 | 0.64 |

## Sampler, per load step

| Phase | Step | Running max | Waiting max | KV use max | GPU use avg | Power avg (W) |
| ----- | ---- | ----------- | ----------- | ---------- | ----------- | ------------- |
| bf16 | c=16 | 16 | 3 | 26% | 88% | 66.5 |
| bf16 | c=64 | 64 | 59 | 100% | 92% | 68.8 |
| bf16 | c=128 | 65 | 115 | 100% | 94% | 69.9 |
| awq | c=16 | 16 | 2 | 8% | 76% | 63.4 |
| awq | c=64 | 64 | 25 | 31% | 86% | 66.4 |
| awq | c=128 | 128 | 117 | 62% | 95% | 69.4 |
| fp8kv | c=16 | 16 | 4 | 16% | 86% | 66.3 |
| fp8kv | c=64 | 64 | 28 | 63% | 85% | 66.4 |
| fp8kv | c=128 | 107 | 119 | 100% | 94% | 69.2 |

Power peaked at 75.3 to 75.9 W in every phase, against the L4's 72 W board limit.

## Quality

| Check | bf16 | awq | fp8kv |
| ----- | ---- | --- | ----- |
| Own prompts, script checks | 22/23 | 22/23 | 7/23 |
| GSM8K flexible-extract | 73.6% ± 2.8 | 70.0% ± 2.9 | 1.2% ± 0.7 |
| GSM8K strict-match | 18.8% | 11.2% | 0.4% |
| Time for the 30 prompts | 111.8 s | 41.0 s | 196.3 s |

- bf16 and awq both fail only prompt 20, which asks for "kitchen" spelled backwards. Their 7 side-by-side answers say the same things.
- Strict-match is low everywhere because the chat model doesn't end its answer in the `####` format, so flexible-extract is the number to compare.
- fp8kv keeps short answers right ("Canberra", "264"). Longer ones fall apart into repeated and broken words ("def def is_prime", "return return False False", a column of "C"), run into the 400-token limit and echo the prompt back.

## Findings

1. GPU use is a poor load signal; the queue is a good one. bf16 averaged 92 to 94% GPU use at both c=64 and c=128, but at c=128 the full KV pool let only 65 requests run while up to 115 waited, and TTFT p50 jumped from 2.3 s to 30.1 s.
2. Run 1 reproduces. bf16 at c=64 gave 281 tok/s against 276, TTFT p99 17.1 s against 17.6 s, and TPOT 199.9 ms against 202.6 ms.
3. AWQ is faster at low and medium load. At c=1 it gave 2.8 times the throughput (TPOT 19.1 ms against 56.8 ms), and at c=64 1.56 times (438 against 281 tok/s). GSM8K dropped 3.6 points, which is inside the error ranges for 250 questions.
4. AWQ slows down at c=128, and I haven't proven why. It was the only phase that ran 128 requests at once (KV at 62%). TPOT went from 120.6 to 443.2 ms, 3.7 times slower for twice the batch, and throughput fell to 280 tok/s. My best guess: at batch 128 the 4-bit Marlin matmuls and the attention become compute bound, unpacking the 4-bit weights adds work, and the L4 is already at its power limit. A rerun with `--max-num-seqs 64`, or an `nsys` profile, would settle it.
5. AWQ at c=64 came in lower than run 1 (438 against 568 tok/s). `vllm bench serve` uses the same random seed for every step, so earlier steps share prompts with later ones. Run 1's c=16 step had 160 prompts against 96 here, so more prefix-cache hits in run 1 are a likely cause. Not proven.
6. The FP8 KV cache gives more room but breaks the answers. It held 1.63 times the tokens, ran 46% faster at c=64 and halved TTFT p99 (9.0 s against 17.1 s), but GSM8K fell from 73.6% to 1.2%. vLLM warns at startup that the FP8 cache "may cause accuracy drop without a proper scaling factor". This checkpoint has no KV scales, so every scale is 1.0 and Qwen2.5's large key values lose precision in `float8_e4m3fn`. The errors build up token by token, which is why long answers break first.
7. vLLM v0.35 has no quick fix. It rejects `--calculate-kv-scales` (`vllm: error: unrecognized arguments: --calculate-kv-scales`). Proper scales need a checkpoint calibrated offline, for example with llm-compressor.
8. Every speed change needs a quality check. fp8kv passed every speed test and failed every reasoning test.

## Infra lessons from this run

| Problem | Fix |
| ------- | --- |
| One-time spot instances reject `instance_initiated_shutdown_behavior` ("UnsupportedOperation: Modifying 'instanceInitiatedShutdownBehavior' is not supported for spot instances"), and Terraform marks the new instance as tainted | `main.tf` now sets it only for on-demand: `var.use_spot ? null : "terminate"`. A one-time spot instance can't be stopped, so the 240 min auto-shutdown still terminates it |
| Terraform outputs are missing after a failed apply | `ssm.sh` falls back to finding the instance by its `Name` tag |
| `get-command-invocation` returns at most 24,000 characters | `fetch.sh` copies the results in 20 KB base64 pieces. About 3 MB took about 25 min |
| `AWS-StartInteractiveCommand` runs as `ssm-user`, which can't read `/home/ubuntu` (mode 750) | Run the command with `sudo` |
| Screen recordings can leak IDs that the page mask misses: the asciinema header `command`, the SSM SessionId, EC2 tables inside iframes, and the public DNS name | Strip the cast header, mask the SessionId in `mask.sh`, walk iframes in `mask.js`, and mask the DNS name |
