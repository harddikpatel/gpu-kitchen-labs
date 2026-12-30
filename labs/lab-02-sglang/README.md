# Lab 2: vLLM vs SGLang on one g6.xlarge (L4, 24 GB)

Same model (Qwen2.5-7B), same GPU and box as lab 1, two serving engines: vLLM v0.35.0 and SGLang v1.0.1, both pinned by digest. One client measures both: AIPerf 0.15.0.

## Questions

1. From 1 to 128 users, which engine gives the lower TTFT p95 and the higher tokens/s?
2. With a long system prompt that every request shares, how much do vLLM prefix caching and SGLang RadixAttention save?
3. Do both engines give the same GSM8K score for the same model?
4. Does an FP8 KV cache keep the GSM8K score on SGLang? On vLLM v0.35 and v0.36 it fell to 0.4% to 2.4% in lab 1b, with or without calibrated scales.

## Phases

| Phase | Engine and model | Load | Quality |
| ----- | ---------------- | ---- | ------- |
| setup | lm-eval 0.4.13 and AIPerf 0.15.0 in venvs, pull both images | none | none |
| vllm | vLLM, `Qwen/Qwen2.5-7B-Instruct`; then again with `--no-enable-prefix-caching` | ramp and prefix test; prefix test only with the cache off | 30 own prompts, GSM8K 250 |
| vllm-awq | vLLM, `Qwen/Qwen2.5-7B-Instruct-AWQ` | ramp | none |
| sglang | SGLang, `Qwen/Qwen2.5-7B-Instruct`; then again with `--disable-radix-cache` | ramp and prefix test; prefix test only with the cache off | 30 own prompts, GSM8K 250 |
| sglang-awq | SGLang, AWQ with `--quantization awq_marlin` | ramp | none |
| sglang-fp8kv | SGLang, `Qwen/Qwen2.5-7B-Instruct` with `--kv-cache-dtype fp8_e4m3`, no scales | none | 30 own prompts, GSM8K 250 |

| Test | AIPerf flags |
| ---- | ------------ |
| Ramp | `--isl 1024 --osl 128`, stddev 0, `--concurrency` 1, 4, 16, 64, 128 |
| Prefix | `--shared-system-prompt-length 2000 --isl 200 --osl 128`, `--concurrency` 16, 64 |

Every request sets `ignore_eos`, so each answer is exactly 128 tokens on both engines.

## Keeping it fair

| Item | vLLM | SGLang |
| ---- | ---- | ------ |
| Listens on | `127.0.0.1:8000` (Docker port on loopback) | `127.0.0.1:8000` (host network, `--host 127.0.0.1`) |
| Context | `--max-model-len 8192` | `--context-length 8192` |
| Memory | `--gpu-memory-utilization 0.90` (whole GPU) | `--mem-fraction-static 0.82` (weights and KV pool only) |
| KV pool, from the start log | `GPU KV cache size` | `max_total_num_tokens` |
| Metrics sampled every 2 s | `vllm:num_requests_running`, `vllm:num_requests_waiting`, `vllm:kv_cache_usage_perc` | `sglang:num_running_reqs`, `sglang:num_queue_reqs`, `sglang:token_usage` |

The two memory settings count different things. 0.82 should give SGLang a KV pool close to vLLM's 71,680 tokens. Compare the two start-log numbers, and report them next to the results.

## Run order

1. In `infra/ec2-gpu-box`:

   ```bash
   terraform plan -var lab=lab-02 -out lab.tfplan
   terraform apply lab.tfplan
   ```

   The defaults are a g6.xlarge on spot with auto-shutdown after 240 min.
2. Wait for the instance to be online in Systems Manager, then `./push.sh`.
3. `./phase.sh setup`, `./phase.sh vllm`, `./phase.sh vllm-awq`, `./phase.sh sglang`, `./phase.sh sglang-awq`, `./phase.sh sglang-fp8kv`.
4. `./fetch.sh ../../results/lab-02-sglang`.
5. `terraform destroy -var lab=lab-02`, then `../../infra/verify-clean.sh`.

About 1.5 to 2 h at 0.62 to 0.68 USD/h spot in us-east-1: about 1 to 1.5 USD.

## Files

| File | Runs on | What |
| ---- | ------- | ---- |
| `lib.sh` | instance | engine start, sampler, AIPerf bench, ramp, prefix test, quality |
| `run-*.sh` | instance | one phase each |
| `ssm.sh`, `push.sh`, `phase.sh`, `fetch.sh` | your machine | run commands and copy files over SSM, no inbound ports |

`quality.py` and `prompts.jsonl` are taken from `../lab-01-run2` by `push.sh`. `lmeval-freeze.txt` and `aiperf-freeze.txt` in the results record the versions pip installed.
