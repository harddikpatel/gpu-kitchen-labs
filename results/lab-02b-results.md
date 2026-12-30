# Lab 02b results: a fair engine rerun, and a second model

Two follow-ups to [lab 02](lab-02-results.md): run vLLM and SGLang again with the batch size held equal, and with SGLang's KV pool raised to vLLM's size; then serve Llama 3.1 8B, a model with 2.3x the KV cache per token. Run kit: [labs/lab-02b-fair-llama/](../labs/lab-02b-fair-llama/). Raw data: [lab-02b-fair-llama/lab02b/](lab-02b-fair-llama/lab02b/).

## Setup

| Item | Value |
| ---- | ----- |
| Instance | `g6.xlarge`, on-demand, us-east-1a, 1x NVIDIA L4, 200 GB gp3 root disk. Spot placement scores were 3 or lower in every zone |
| Engines | Same as lab 02: vLLM `v0.35.0-x86_64` (`sha256:2bc6605f...d9ff`), SGLang `v1.0.1` (`sha256:a5e89fd8...1850`) |
| Load | AIPerf 0.15.0, 1,024 in / 128 out, `ignore_eos`. Cap and pool phases: c = 16, 64, 128. Llama: c = 1, 4, 16, 64, 128 |
| Quality | 30 own prompts (23 with automatic checks) and GSM8K 250 questions, 5-shot, lm-eval 0.4.13, seed 1234 |
| Session | 13:54 to 15:39 UTC, 1 h 45 min, about 1.45 USD (0.8048 USD/h on-demand plus disk) |

## Phases

| Phase | Change from lab 02 | KV pool (tokens) |
| ----- | ------------------ | ---------------- |
| cap, vLLM | `--max-num-seqs 48` | 79,872 |
| cap, SGLang | `--max-running-requests 48` | 66,853 |
| pool, SGLang | `--mem-fraction-static 0.835` instead of 0.82 | 72,979 |
| llama, vLLM | `unsloth/Llama-3.1-8B-Instruct` at commit `4699cc75`, BF16 | 26,112 |
| llama, vLLM | same, `--kv-cache-dtype fp8` | 39,936 |

48 requests x 1,152 tokens = 55,296, below every pool in the cap phase, so the cap, not the pool, set the largest batch.

vLLM's pool with `--max-num-seqs 48` is 11% larger than lab 02's 71,680. The start log shows 4.46 GiB available for the KV cache against 4.34 GiB in lab 02, and vLLM captured 24 CUDA graphs instead of 86, since it no longer needs graphs for batches above 48. The 3% more memory does not fully explain 11% more tokens; this run does not show where the rest comes from. It does not change the cap result, because the cap kept the batch at 48 or below.

## Equal batch cap (48 on both)

| c | vLLM tok/s | SGLang tok/s | vLLM TTFT p50 / p95 (ms) | SGLang TTFT p50 / p95 (ms) | vLLM ITL p50 (ms) | SGLang ITL p50 (ms) |
| - | ---------- | ------------ | ------------------------ | -------------------------- | ----------------- | ------------------- |
| 16 | 171 | 144 | 1,549 / 3,276 | 3,155 / 15,272 | 80.8 | 73.1 |
| 64 | 272 | 271 | 6,164 / 20,039 | 10,229 / 26,581 | 163.1 | 112.9 |
| 128 | 270 | 265 | 41,157 / 46,130 | 47,702 / 54,178 | 165.9 | 121.9 |

Requests in the batch (sampler, every 2 s between the start and end marks):

| c | vLLM running max / avg | SGLang running max / avg | vLLM waiting avg | SGLang waiting avg |
| - | ---------------------- | ------------------------ | ---------------- | ------------------ |
| 16 | 16 / 12.6 | 16 / 8.6 | 0.3 | 0.7 |
| 64 | 48 / 39.9 | 48 / 28.8 | 14.6 | 19.7 |
| 128 | 48 / 43.3 | 48 / 31.8 | 68.3 | 74.5 |

Both engines reach the cap of 48, but SGLang keeps fewer requests in the running batch on average: 28.8 against 39.9 at c=64. The pattern from lab 02 stays: same throughput, lower ITL and higher TTFT on SGLang. The ITL gap at c=64 is 163 vs 113 ms (44%), against 208 vs 131 ms (59%) in lab 02.

SGLang's c=16 throughput (144 against 171 tok/s) and TTFT p95 (15.3 s) are low because of the first requests after start, as in lab 02 at c=1. This phase has no c=1 warm-up step.

## Larger SGLang pool

| c | tok/s | TTFT p50 / p95 (ms) | ITL p50 (ms) | Running max / avg | Waiting avg |
| - | ----- | ------------------- | ------------ | ----------------- | ----------- |
| 16 | 143 | 3,426 / 15,482 | 73.0 | 16 / 8.1 | 0.5 |
| 64 | 276 | 8,958 / 16,519 | 145.8 | 63 / 34.6 | 13.7 |
| 128 | 283 | 35,981 / 44,552 | 142.9 | 63 / 38.6 | 65.1 |

At c=64, against lab 02:

| | vLLM (lab 02) | SGLang (lab 02, 66,853) | SGLang (pool, 72,979) |
| --- | --- | --- | --- |
| Running max / avg | 64 / 49.4 | 57 / 32.5 | 63 / 34.6 |
| ITL p50 | 208.4 ms | 130.5 ms | 145.8 ms |
| TTFT p50 | 3.1 s | 9.0 s | 9.0 s |
| Throughput | 263 tok/s | 275 tok/s | 276 tok/s |

With room for 63 requests, SGLang still averages about 35 running, and its TTFT p50 stays at 9.0 s. The smaller pool in lab 02 lowered SGLang's largest batch, but it was not what kept its average batch low.

## Llama 3.1 8B (vLLM, BF16)

Predicted against measured:

| Item | Predicted | Measured |
| ---- | --------- | -------- |
| KV cache per token | 131,072 bytes (2 x 32 x 8 x 128 x 2) | 26,112 x 131,072 bytes = 3.19 GiB, of 3.72 GiB available in the start log |
| Weights | about 15.0 GiB | 14.96 GiB |
| KV pool | about 26,000 tokens | 26,112 tokens |
| Ramp requests that fit at once | about 22 | 22.7 by pool, 23 at most in the sampler |

Ramp:

| c | tok/s | TTFT p50 / p95 (ms) | ITL p50 (ms) | Running max / avg | Waiting avg |
| - | ----- | ------------------- | ------------ | ----------------- | ----------- |
| 1 | 16 | 318 / 324 | 59.6 | 1 / 0.8 | 0.0 |
| 4 | 57 | 575 / 1,157 | 65.4 | 4 / 3.1 | 0.0 |
| 16 | 156 | 1,731 / 3,142 | 91.5 | 16 / 13.4 | 0.2 |
| 64 | 165 | 34,791 / 35,769 | 118.6 | 23 / 19.4 | 35.2 |
| 128 | 164 | 85,491 / 85,893 | 119.4 | 23 / 20.1 | 89.7 |

Throughput stops rising after c=16, at about 165 tok/s, because the batch can't grow past 23. From c=64 on, the extra requests wait, and TTFT p50 jumps to 35 s at c=64 and 85 s at c=128. Qwen2.5-7B on the same engine and GPU reached 263 tok/s at c=64. At 0.8048 USD/h, 165 tok/s is about 1.35 USD per 1M output tokens, against 0.85 USD for Qwen at c=64.

## Quality (Llama 3.1 8B)

| Run | KV pool | GSM8K flexible / strict | Own prompts |
| --- | ------- | ----------------------- | ----------- |
| BF16 | 26,112 | 82.4% / 80.8% (± 2.4) | 22 / 23 |
| FP8 KV cache | 39,936 (1.53x) | 84.0% / 82.4% (± 2.3) | 22 / 23 |

The FP8 KV cache, without calibrated scales, keeps Llama's score within one standard error. On Qwen2.5-7B the same setting dropped GSM8K to 1.2% on both vLLM (lab 01) and SGLang (lab 02). The collapse belongs to that model, not to the FP8 KV cache in general.

## Answers to the lab questions

1. **Equal batch size:** yes, the pattern stays. With both capped at 48, SGLang still gives the lower ITL (112.9 vs 163.1 ms at c=64) and vLLM the lower TTFT (6.2 vs 10.2 s), at equal throughput (272 vs 271 tok/s). SGLang reaches the cap but averages 28.8 requests running against vLLM's 39.9.
2. **Larger SGLang pool:** no, the gap does not close. With a pool of 72,979 tokens, SGLang runs up to 63 at once but still averages 34.6 against vLLM's 49.4, and TTFT p50 stays at 9.0 s. So the gap comes from how each scheduler fills the batch, not from memory. A likely cause is that SGLang does not mix prefill and decode in one batch by default (`--enable-mixed-chunk` off), while vLLM V1 does; this run does not test that flag.
3. **Llama 3.1 8B:** about 22 requests fit at once, as predicted from 131,072 bytes per token. Throughput stops at about 165 tok/s from c=16 on, and the queue sets TTFT above that.
4. **FP8 KV cache on Llama:** no collapse. GSM8K 84.0% against 82.4% in BF16, with a 1.53x larger pool.

## Next checks

- SGLang with `--enable-mixed-chunk`, to test the scheduler explanation in answer 2.
- Llama with AWQ weights: about 9 GiB freed, as with Qwen for the KV cache, which should raise the batch well past 23.
