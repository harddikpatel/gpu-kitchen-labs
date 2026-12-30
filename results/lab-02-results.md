# Lab 02 results: vLLM vs SGLang on one NVIDIA L4

Same model, GPU and load on two serving engines, plus the follow-up checks on the FP8 KV cache collapse from labs 01 and 01b. Raw data, including the layer-skip runs (`*-fp8kv-skip0*`), is in [lab-02-sglang/lab02/](lab-02-sglang/lab02/).

## Setup

| Item | Value |
| ---- | ----- |
| Instance | `g6.xlarge`, spot (one-time), us-east-1a, 1x NVIDIA L4 (23,034 MiB), 200 GB gp3 root disk |
| Price | About 0.635 USD/h spot (on-demand 0.8048 USD/h). us-east-1a had the best spot placement score (6) |
| Engines | vLLM `v0.35.0-x86_64` (`sha256:2bc6605f...d9ff`), SGLang `v1.0.1` (`sha256:a5e89fd8...1850`) |
| Server flags | vLLM `--max-model-len 8192 --gpu-memory-utilization 0.90`; SGLang `--context-length 8192 --mem-fraction-static 0.82` |
| Load | AIPerf 0.15.0. Ramp: 1,024 in / 128 out, c = 1, 4, 16, 64, 128. Prefix: 2,000-token shared system prompt, 200 in / 128 out, c = 16, 64. `ignore_eos` on every request |
| Quality | 30 own prompts (23 with automatic checks) and GSM8K 250 questions, 5-shot, lm-eval 0.4.13, seed 1234 |
| Session | About 3.4 h and about 2.2 USD |

## KV pool

| Engine | Model | KV pool (tokens) | vs vLLM bf16 |
| ------ | ----- | ---------------- | ------------ |
| vLLM | bf16 | 71,680 | 1.00x |
| SGLang | bf16 | 66,853 | 0.93x |
| vLLM | AWQ | 237,568 | 3.31x |
| SGLang | AWQ | 233,765 | 3.26x |
| SGLang | bf16, FP8 KV | 133,706 | 1.87x |
| vLLM | bf16, FP8 KV, layer 0 in BF16 | 112,640 | 1.57x |
| vLLM | bf16, FP8 KV, layers 0 and 27 in BF16 | 108,544 | 1.51x |

`--mem-fraction-static 0.82` left SGLang's pool 7% below vLLM's. The engine comparison below is close to, not exactly at, an equal KV budget.

## Ramp: bf16

| c | vLLM tok/s | SGLang tok/s | vLLM TTFT p50 / p95 (ms) | SGLang TTFT p50 / p95 (ms) | vLLM ITL p50 (ms) | SGLang ITL p50 (ms) |
| - | ---------- | ------------ | ------------------------ | -------------------------- | ----------------- | ------------------- |
| 1 | 17 | 14 | 295 / 303 | 343 / 8,163 | 56.8 | 56.8 |
| 4 | 62 | 61 | 541 / 1,128 | 872 / 1,252 | 60.8 | 59.0 |
| 16 | 182 | 180 | 1,639 / 2,703 | 2,264 / 4,392 | 81.0 | 71.6 |
| 64 | 263 | 275 | 3,137 / 12,477 | 9,007 / 27,369 | 208.4 | 130.5 |
| 128 | 264 | 276 | 33,223 / 42,133 | 37,449 / 56,154 | 213.1 | 138.8 |

## Ramp: AWQ

| c | vLLM tok/s | SGLang tok/s | vLLM TTFT p50 / p95 (ms) | SGLang TTFT p50 / p95 (ms) | vLLM ITL p50 (ms) | SGLang ITL p50 (ms) |
| - | ---------- | ------------ | ------------------------ | -------------------------- | ----------------- | ------------------- |
| 1 | 46 | 31 | 342 / 346 | 387 / 7,368 | 19.2 | 19.1 |
| 4 | 148 | 141 | 531 / 1,215 | 1,342 / 1,505 | 22.6 | 20.2 |
| 16 | 287 | 283 | 1,764 / 3,854 | 2,491 / 5,144 | 47.9 | 37.3 |
| 64 | 396 | 423 | 2,709 / 11,185 | 2,913 / 15,956 | 136.1 | 120.3 |
| 128 | 251 | 295 | 3,613 / 38,311 | 23,533 / 43,872 | 502.9 | 250.6 |

SGLang's c=1 TTFT p95 (8.2 s bf16, 7.4 s AWQ) comes from the first request after start; the c=1 tok/s for SGLang is lower for the same reason. ITL at c=1 is identical on both engines, as expected for a bandwidth-bound decode.

### Requests in the batch (bf16, sampler)

| c | vLLM running max / avg | SGLang running max / avg | vLLM waiting avg | SGLang waiting avg |
| - | ---------------------- | ------------------------ | ---------------- | ------------------ |
| 16 | 16 / 13.1 | 16 / 10.3 | 0.4 | 0.7 |
| 64 | 64 / 49.4 | 57 / 32.5 | 6.0 | 14.8 |
| 128 | 65 / 54.0 | 57 / 35.9 | 58.7 | 69.6 |

One ramp request needs 1,024 + 128 = 1,152 tokens, so 64 requests need 73,728, more than either pool. SGLang's smaller pool (66,853 tokens, about 58 requests) capped its batch at 57. A smaller batch gives a lower ITL and leaves more requests waiting, so most of the TTFT and ITL gap at c=64 and c=128 comes from batch size, not from per-step speed. At c=16, where both engines run all 16 requests, ITL p50 is 81.0 vs 71.6 ms (12%). Scheduler defaults also differ (vLLM V1 batches chunked prefill with decodes; SGLang `--enable-mixed-chunk` is off), and this data can't separate that effect. From `samples-*-bf16.csv` between the `marks-*-bf16.csv` start and end marks.

## Prefix caching (bf16)

| Engine | Cache | c=16 tok/s | c=16 TTFT p50 (ms) | c=64 tok/s | c=64 TTFT p50 / p95 (ms) |
| ------ | ----- | ---------- | ------------------ | ---------- | ------------------------ |
| vLLM | prefix caching on | 219 | 911 | 675 | 756 / 2,195 |
| vLLM | `--no-enable-prefix-caching` | 115 | 2,238 | 133 | 33,359 / 42,519 |
| SGLang | RadixAttention on | 218 | 1,001 | 702 | 714 / 3,171 |
| SGLang | `--disable-radix-cache` | 105 | 6,085 | 130 | 39,701 / 58,571 |

## Quality

| Engine | Model / KV | GSM8K 250 | Own prompts (auto checks) |
| ------ | ---------- | --------- | ------------------------- |
| vLLM | bf16 | 71.6% ± 2.9 | 22/23 |
| SGLang | bf16 | 72.8% ± 2.8 | 22/23 |
| SGLang | bf16, FP8 e4m3 KV, scales 1.0 | 1.2% ± 0.7 | 12/23 |
| vLLM | bf16, FP8 KV, layer 0 in BF16 | 72.0% ± 2.9 | 22/23 |
| vLLM | bf16, FP8 KV, layers 0 and 27 in BF16 | 72.0% ± 2.9 | 22/23 |

Prompt 20 fails its automatic check on every phase, as in labs 01 and 01b.

## FP8 KV cache: cause and fix

Lab 01b ruled out clipping, the scales, the attention kernel, FP8 queries, torch.compile and CUDA graphs, and vLLM v0.35 vs v0.36. Two checks remained.

1. **Engine:** SGLang has its own Qwen2 implementation. With `--kv-cache-dtype fp8_e4m3` and no scales (log: "Using FP8 KV cache but no scaling factors provided. Defaulting to scaling factors of 1.0.") GSM8K is 1.2%. The collapse is not specific to vLLM or its Transformers backend.
2. **Layer:** vLLM with `--kv-cache-dtype fp8 --kv-cache-dtype-skip-layers 0` keeps layer 0's KV cache in BF16 and the other 27 layers in FP8. GSM8K is 72.0%, level with bf16, and the KV pool is 1.57x bf16. Also skipping layer 27, which has the largest `k_scale` (0.9375), changes nothing.

Layer 0 alone causes the collapse. Its keys are not the largest (calibrated `k_scale` 0.3848, below layer 27), so the failure is not range but resolution: one per-tensor scale cannot represent layer 0's key distribution in FP8. The layer-skip test came from a reader's pointer to a paper that keeps the first layer's keys at higher precision on Qwen2.5-7B.

## Cost per 1M output tokens

Output tokens only, from the ramp and prefix tables above. On-demand is 0.8048 USD/h, the rate labs 01 and 01b use; spot is the 0.635 USD/h this session paid.

| Model | c | vLLM on-demand | SGLang on-demand | vLLM spot | SGLang spot |
| ----- | - | -------------- | ---------------- | --------- | ----------- |
| bf16 | 1 | 13.15 | 15.97 | 10.38 | 12.60 |
| bf16 | 4 | 3.61 | 3.66 | 2.84 | 2.89 |
| bf16 | 16 | 1.23 | 1.24 | 0.97 | 0.98 |
| bf16 | 64 | 0.85 | 0.81 | 0.67 | 0.64 |
| bf16 | 128 | 0.85 | 0.81 | 0.67 | 0.64 |
| AWQ | 1 | 4.86 | 7.21 | 3.83 | 5.69 |
| AWQ | 4 | 1.51 | 1.59 | 1.19 | 1.25 |
| AWQ | 16 | 0.78 | 0.79 | 0.61 | 0.62 |
| AWQ | 64 | 0.56 | 0.53 | 0.45 | 0.42 |
| AWQ | 128 | 0.89 | 0.76 | 0.70 | 0.60 |

| Prefix test (bf16) | c | vLLM on-demand | SGLang on-demand |
| ------------------ | - | -------------- | ---------------- |
| Cache on | 16 | 1.02 | 1.03 |
| Cache off | 16 | 1.94 | 2.13 |
| Cache on | 64 | 0.33 | 0.32 |
| Cache off | 64 | 1.68 | 1.72 |

All values in USD. SGLang's c=1 cost is high because of the slow first request after start (see the ramp note). From c=16 up, the two engines are within 6% of each other, except AWQ at c=128, where SGLang is 15% cheaper. The cheapest point on the L4 is the prefix test with the cache on: 0.32 to 0.33 USD on-demand, about 5x cheaper than with the cache off.

## Answers to the lab questions

1. **Latency and throughput:** throughput is within 5% on bf16 (SGLang 275 vs vLLM 263 tok/s at c=64). On AWQ, SGLang is 7% ahead at c=64 and 18% ahead at c=128. Under load, SGLang gives the lower ITL (131 vs 208 ms at c=64 bf16) and vLLM the lower TTFT (3.1 vs 9.0 s p50). Most of that gap comes from batch size: SGLang ran at most 57 requests at once against vLLM's 64 (see Requests in the batch). vLLM gives the lower TTFT p95 at every concurrency.
2. **Prefix caching:** at c=64 with a 2,000-token shared prompt, both engines give about 5x the throughput (vLLM 133 to 675, SGLang 130 to 702 tok/s) and cut TTFT p50 from 33 to 40 s to under 0.8 s.
3. **Quality:** GSM8K 71.6% (vLLM) vs 72.8% (SGLang), within one standard error; own prompts 22/23 on both.
4. **FP8 KV on SGLang:** no; GSM8K 1.2%. Keeping layer 0 in BF16 fixes it (72.0% on vLLM).

Also confirmed on the L4: AWQ peaks at c=64 and drops at c=128 on both engines (vLLM 396 to 251, SGLang 423 to 295 tok/s), while the L40S in lab 01b keeps rising (1,562 to 1,801). The slowdown follows the GPU's compute, not the engine.
