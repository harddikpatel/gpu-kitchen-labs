# Labs 01, 01b and 02 side by side

One model, `Qwen2.5-7B-Instruct`, on two GPUs and two engines. Details and raw data are in [lab-01-results.md](lab-01-results.md), [lab-01b-results.md](lab-01b-results.md) and [lab-02-results.md](lab-02-results.md).

## Setups

| Run | GPU | Engine | Load tool | Price used for cost |
| --- | --- | ------ | --------- | ------------------- |
| Lab 01 run 2 | L4, 24 GB (`g6.xlarge`) | vLLM v0.35.0 | `vllm bench serve` | 0.8048 USD/h on-demand |
| Lab 02 | L4, 24 GB (`g6.xlarge`) | vLLM v0.35.0 | AIPerf 0.15.0 | 0.8048 USD/h on-demand |
| Lab 02 | L4, 24 GB (`g6.xlarge`) | SGLang v1.0.1 | AIPerf 0.15.0 | 0.8048 USD/h on-demand |
| Lab 01b | L40S, 48 GB (`g6e.xlarge`) | vLLM v0.35.0 | `vllm bench serve` | 1.861 USD/h on-demand |

All runs: 1,024 tokens in, 128 out, `--max-model-len 8192` (SGLang `--context-length 8192`). Cost counts output tokens only.

## Results

| Metric | L4 vLLM (01) | L4 vLLM (02) | L4 SGLang (02) | L40S vLLM (01b) |
| ------ | ------------ | ------------ | -------------- | --------------- |
| KV pool, bf16 (tokens) | 71,680 | 71,680 | 66,853 | 447,488 |
| KV pool, AWQ (tokens) | 237,568 | 237,568 | 233,765 | 613,376 |
| Time per token at c=1, bf16 (ms) | 56.8 | 56.8 | 56.8 | 20.5 |
| Time per token at c=1, AWQ (ms) | 19.1 | 19.2 | 19.1 | 7.8 |
| Output tok/s at c=64, bf16 | 281 | 263 | 275 | 1,178 |
| Output tok/s at c=64, AWQ | 438 | 396 | 423 | 1,562 |
| Output tok/s at c=128, AWQ | 280 | 251 | 295 | 1,801 |
| Cost per 1M tok at c=64, bf16 (USD) | 0.80 | 0.85 | 0.81 | 0.44 |
| Cost per 1M tok at c=64, AWQ (USD) | 0.51 | 0.56 | 0.53 | 0.33 |
| Lowest cost per 1M tok (USD) | 0.51 (AWQ, c=64) | 0.33 (prefix cache, c=64) | 0.32 (prefix cache, c=64) | 0.25 (FP8 weights, c=128) |
| GSM8K 250, bf16 | 73.6% ± 2.8 | 71.6% ± 2.9 | 72.8% ± 2.8 | 72.4% ± 2.8 |
| GSM8K 250, AWQ | 70.0% ± 2.9 | not run | not run | 69.6% ± 2.9 |
| GSM8K 250, FP8 KV cache | 1.2% ± 0.7 | 72.0% ± 2.9 (layer 0 in BF16) | 1.2% ± 0.7 | 1.6% ± 0.8 |

Time per token is TPOT in labs 01 and 01b and ITL p50 in lab 02. The prefix-cache rows in lab 02 use a different load (2,000-token shared prompt, 200 in, 128 out), so they are the lowest cost for that traffic, not for the ramp.

## What the comparison shows

1. **The GPU matters more than the engine.** On the same L4, vLLM and SGLang are within 6% on cost from c=16 up; the one exception is AWQ at c=128, where SGLang is 15% cheaper. The L40S costs 2.3 times more per hour and still comes out 45% cheaper per 1M tokens at c=64 on bf16.
2. **Memory beyond the weights is what buys concurrency.** The weights take about 14.3 GiB on both cards, so twice the memory gives 6.2 times the KV pool (71,680 to 447,488 tokens).
3. **The load tool moves the numbers a little.** Lab 01 and lab 02 ran the same vLLM image on the same instance type; AIPerf reports 6 to 10% less throughput at c=64 than `vllm bench serve`. Compare engines inside one lab, not across labs.
4. **Shared prompts change the cost more than any engine choice.** With a 2,000-token shared system prompt at c=64, the cache cuts the cost about 5x on both engines.
5. **The FP8 KV collapse is one layer.** It fails the same way on both engines and both GPUs, and on vLLM, keeping layer 0 in BF16 fixes it with 1.57x the KV pool.
6. **The 4-bit slowdown at 128 follows the GPU.** AWQ drops from c=64 to c=128 on the L4 with both engines, and keeps rising on the L40S.
