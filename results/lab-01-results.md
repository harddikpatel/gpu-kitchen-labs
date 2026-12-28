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
