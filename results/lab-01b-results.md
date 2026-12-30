# Lab 01b results: Qwen2.5-7B on one NVIDIA L40S

Same model, same vLLM image and same run kit as lab 1 run 2, on a GPU with about twice the memory and 2.9 times the memory bandwidth. Raw data is in [lab-01b-g6e/lab01b/](lab-01b-g6e/lab01b/); the checks run after the archive was built are in [lab-01b-g6e/extra-fp8kv-tests.txt](lab-01b-g6e/extra-fp8kv-tests.txt).

## Setup

| Item | Value |
| ---- | ----- |
| Instance | `g6e.xlarge`, on-demand, us-east-1a, 1x NVIDIA L40S (46,068 MiB), 200 GB gp3 root disk |
| Price | 1.861 USD/h on-demand. Spot wasn't used because placement scores were 1 in every us-east-1 zone. us-east-1b had no on-demand capacity, so the box ran in us-east-1a |
| Engine | vLLM `v0.35.0-x86_64`, pinned by digest; one extra check on `v0.36.0-x86_64` (`sha256:c2e25b009b8319d13555ef770547208444d6d5d8ab6eed6ef407871863a32ec1`) |
| Server flags | `--max-model-len 8192 --gpu-memory-utilization 0.90` |
| Load | `vllm bench serve`, random dataset, 1,024 tokens in, 128 out, c = 1, 4, 16, 64, 128, 256 |
| Quality | 30 own prompts (23 with automatic checks) and GSM8K 250 questions, 5-shot, lm-eval 0.4.13, seed 1234 |
| Calibration | llm-compressor 0.16.0, torch 2.15.0, transformers 5.27.1, compressed-tensors 0.21.0; 512 ultrachat samples, 2,048 tokens each |
| Session | About 2 h 6 min and about 3.9 USD. `terraform destroy` removed 6 resources and `verify-clean.sh` came back CLEAN |

## Memory and KV cache

| Phase | Weights (log) | KV cache tokens | vs bf16 | vs L4 (lab 1) |
| ----- | ------------- | --------------- | ------- | ------------- |
| bf16 | 14.28 GiB | 447,488 | 1.00x | 71,680 (6.2x) |
| awq | 5.28 GiB | 613,376 | 1.37x | 237,568 (2.6x) |
| fp8w | 8.17 GiB | 556,032 | 1.24x | not run on L4 |
| fp8kv (any variant) | 14.28 GiB | 866,304 | 1.94x | 116,736 (7.4x) |

The paper estimate was 44.7 GiB x 0.90 - 14.3 GiB - 1.5 GiB = about 24 GiB, so about 450,000 tokens. vLLM logged 6,992 blocks in 23.9 GiB and 447,488 tokens, within 1% of it. Bytes per token are 57,344, the same as on the L4.

## Speed

TPOT is the time per generated token after the first. Cost counts output tokens only, at 1.861 USD/h.

| Phase | c | OK | TTFT p50 / p99 (ms) | TPOT p50 (ms) | Output tok/s | Cost per 1M tok (USD) |
| ----- | - | -- | ------------------- | ------------- | ------------ | --------------------- |
| bf16 | 1 | 8/8 | 81 / 86 | 20.5 | 48 | 10.82 |
| bf16 | 4 | 24/24 | 143 / 305 | 21.8 | 173 | 2.98 |
| bf16 | 16 | 96/96 | 431 / 867 | 26.8 | 554 | 0.93 |
| bf16 | 64 | 256/256 | 482 / 2,483 | 49.1 | 1,178 | 0.44 |
| bf16 | 128 | 512/512 | 747 / 9,566 | 43.9 | 1,581 | 0.33 |
| bf16 | 256 | 1024/1024 | 4,404 / 25,932 | 269.7 | 876 | 0.59 |
| awq | 1 | 8/8 | 78 / 81 | 7.8 | 120 | 4.30 |
| awq | 4 | 24/24 | 160 / 304 | 8.0 | 418 | 1.24 |
| awq | 16 | 96/96 | 452 / 1,001 | 13.8 | 987 | 0.52 |
| awq | 64 | 256/256 | 513 / 2,615 | 37.8 | 1,562 | 0.33 |
| awq | 128 | 512/512 | 767 / 9,976 | 31.8 | 1,801 | 0.29 |
| awq | 256 | 1024/1024 | 1,871 / 25,730 | 62.3 | 1,498 | 0.35 |
| awq-seq64 | 64 | 256/256 | 680 / 5,042 | 51.1 | 1,146 | 0.45 |
| awq-seq64 | 128 | 512/512 | 2,740 / 11,304 | 18.1 | 1,775 | 0.29 |
| fp8w | 1 | 8/8 | 65 / 67 | 14.1 | 69 | 7.48 |
| fp8w | 4 | 24/24 | 107 / 231 | 14.5 | 259 | 2.00 |
| fp8w | 16 | 96/96 | 288 / 666 | 18.7 | 787 | 0.66 |
| fp8w | 64 | 256/256 | 403 / 1,996 | 36.3 | 1,655 | 0.31 |
| fp8w | 128 | 512/512 | 582 / 7,180 | 33.3 | 2,088 | 0.25 |
| fp8w | 256 | 1024/1024 | 2,501 / 20,040 | 77.5 | 1,566 | 0.33 |
| fp8kv-cal | 1 | 8/8 | 81 / 86 | 20.2 | 48 | 10.72 |
| fp8kv-cal | 4 | 24/24 | 146 / 309 | 21.6 | 175 | 2.96 |
| fp8kv-cal | 16 | 96/96 | 378 / 732 | 26.2 | 565 | 0.92 |
| fp8kv-cal | 64 | 256/256 | 458 / 2,468 | 46.3 | 1,251 | 0.41 |
| fp8kv-cal | 128 | 512/512 | 640 / 8,411 | 41.4 | 1,794 | 0.29 |
| fp8kv-cal | 256 | 1024/1024 | 1,520 / 18,714 | 53.0 | 2,123 | 0.24 |

fp8kv-cal speed is shown for the KV pool size only: its answers are wrong (see Quality).

| Item | L4 (lab 1) | L40S | Ratio |
| ---- | ---------- | ---- | ----- |
| bf16 TPOT at c=1 | 56.8 ms | 20.5 ms (floor 15.2 GB / 864 GB/s = 17.6 ms) | 2.8x faster |
| awq TPOT at c=1 | 19.1 ms | 7.8 ms (floor 6.6 ms) | 2.4x faster |
| bf16 tok/s at c=64 | 281 | 1,178 | 4.2x |
| bf16 cost per 1M tok at c=64, on-demand | 0.80 USD (0.8048 USD/h) | 0.44 USD (1.861 USD/h) | 45% cheaper |

## Quality

GSM8K is the flexible-extract score, 250 questions, with the standard error.

| Phase | KV cache | GSM8K 250 | Own prompts (auto checks) |
| ----- | -------- | --------- | ------------------------- |
| bf16 | BF16 | 72.4% ± 2.8 | 22/23 |
| awq | BF16 | 69.6% ± 2.9 | 22/23 |
| fp8w | BF16 | 71.2% ± 2.9 | 22/23 |
| fp8kv | FP8 e4m3, scales 1.0 | 1.6% ± 0.8 | 7/23 |
| fp8kv-e5m2 | FP8 e5m2, scales 1.0 | 0.4% ± 0.4 | 7/23 |
| fp8kv-cal | FP8 e4m3, calibrated scales | 1.6% ± 0.8 | 10/23 |

Prompt 20 fails its automatic check on every phase, also on bf16, so it is a check to look at, not a model loss.

## FP8 KV cache: where the collapse comes from

Lab 1 showed GSM8K falling from 73.6% to 1.2% with an FP8 KV cache. The question was whether a few large keys get clipped at 448, the largest e4m3 value, when every scale is 1.0.

The calibrated scales say no. The largest `k_scale` is 0.9375 on layer 27, so the largest key is about 0.9375 x 448 = 420, under the e4m3 limit. No layer has a `k_scale` above 1 (0 of 28); most layers sit between 0.03 and 0.17 for keys and between 0.004 and 0.06 for values ([kv-scales.csv](lab-01b-g6e/lab01b/kv-scales.csv)).

Each later check changed one thing and kept FP8 KV on:

| Check | What changed | GSM8K 250 |
| ----- | ------------ | --------- |
| fp8kv | control, FLASHINFER, scales 1.0 | 1.6% |
| fp8kv-e5m2 | format with about 128 times the range | 0.4% |
| fp8kv-cal | calibrated per-tensor scales | 1.6% |
| fp8kv-native | `--model-impl vllm` (vLLM still loaded the Transformers backend) | 1.6% |
| fp8kv-noq | FLASHINFER with `disable_flashinfer_q_quantization=true` | 1.6% |
| fp8kv-triton | `--attention-backend TRITON_ATTN` | 0.4% |
| fp8kv-eager | `--enforce-eager` (no torch.compile, no CUDA graphs) | 0.8% |
| fp8kv-v036 | vLLM `v0.36.0` | 2.4% |

What this rules out: clipping, the scales, the FlashInfer kernel, FP8 queries, torch.compile and CUDA graphs, and a bug fixed in v0.36. What every failing run shares: vLLM loads Qwen2 through its Transformers modeling backend ("Using Transformers modeling backend" in each start log), and the KV cache is FP8. The next check runs the same model with an FP8 KV cache on SGLang, which has its own Qwen2 code (lab 2, phase `sglang-fp8kv`).

Caveat on fp8kv-cal: the start log does not say whether the scales were read. The checkpoint config has `kv_cache_scheme` set (FP8, per tensor, static), and the result matches the run without scales.

## Answers to the lab questions

1. **KV tokens:** 447,488, 6.2 times the L4's 71,680. Twice the memory gives 6.2 times the KV room, because the weights take the same 14.3 GiB on both cards.
2. **One answer at c=1:** 20.5 ms per token for bf16 (86% of the bandwidth floor) and 7.8 ms for AWQ.
3. **Cost per 1M tokens:** at c=64, 0.44 USD on the L40S against 0.80 USD on the L4, both on-demand, although the hourly price is 2.3 times higher. The cheapest point is fp8w at c=128, 0.25 USD.
4. **AWQ at c=128:** no slowdown here; throughput still rises from 1,562 to 1,801 tok/s. `--max-num-seqs 64` gives the same throughput at c=128 (1,775) and a 3.6 times higher TTFT p50, because half the requests wait in the queue. The awq-seq64 c=64 number (1,146 tok/s) was the first bench after a server restart and is probably a cold start.
5. **Calibrated FP8 KV scales:** they do not bring GSM8K back on vLLM v0.35, and clipping is not the cause (see above).
6. **FP8 weights:** the best result overall: 14.1 ms TPOT at c=1, 2,088 tok/s at c=128, and GSM8K 71.2%, inside the error range of bf16.

Past c=128 the box is saturated: bf16 at c=256 drops to 876 tok/s with a 270 ms TPOT.
