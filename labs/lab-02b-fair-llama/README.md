# Lab 2b: a fair engine rerun, and a second model

Same box, images and client as lab 2 (g6.xlarge, L4 24 GB; vLLM v0.35.0 and SGLang v1.0.1 pinned by digest; AIPerf 0.15.0). Two follow-ups to lab 2.

## Questions

1. In lab 2 at c=64, SGLang ran at most 57 requests at once against vLLM's 64, because its KV pool was 7% smaller. With the same batch size on both, does SGLang still give the lower ITL, and vLLM the lower TTFT?
2. With SGLang's KV pool raised to vLLM's size, does the c=64 gap close?
3. A model with a bigger KV cache per token: how many requests fit on the L4, and where does throughput stop rising?
4. Is the FP8 KV cache collapse specific to Qwen2.5-7B, or does Llama 3.1 8B fail the same way?

## Phases

| Phase | Engine and model | Change from lab 2 | Load | Quality |
| ----- | ---------------- | ----------------- | ---- | ------- |
| setup | lm-eval 0.4.13 and AIPerf 0.15.0 in venvs, pull both images | none | none | none |
| cap | vLLM, then SGLang, `Qwen/Qwen2.5-7B-Instruct` BF16 | vLLM `--max-num-seqs 48`, SGLang `--max-running-requests 48` | c = 16, 64, 128 | none |
| pool | SGLang, `Qwen/Qwen2.5-7B-Instruct` BF16 | `--mem-fraction-static 0.835` instead of 0.82 | c = 16, 64, 128 | none |
| llama | vLLM, `unsloth/Llama-3.1-8B-Instruct` BF16; then again with `--kv-cache-dtype fp8` | new model | full ramp, BF16 only | 30 own prompts and GSM8K 250, both runs |

Load is the lab 2 ramp: `--isl 1024 --osl 128`, stddev 0, `ignore_eos` on every request. 48 x 1,152 tokens = 55,296, below both KV pools, so in the cap phase the pool never limits the batch.

## What to expect, on paper

| Item | Qwen2.5-7B | Llama 3.1 8B |
| ---- | ---------- | ------------ |
| Layers, KV heads, head size | 28, 4, 128 | 32, 8, 128 |
| KV cache per token (BF16) | 57,344 bytes | 131,072 bytes (2.3x) |
| Weights (BF16) | about 14.3 GiB | about 15.0 GiB |
| KV pool on the L4 at 0.90 | 71,680 tokens (measured) | about 3.2 GiB, about 26,000 tokens |
| Ramp requests (1,152 tokens) that fit at once | about 62 | about 22 |

So Llama should stop gaining throughput well before c=64, and its TTFT should climb from c=64 on, as the queue grows.

## The Llama weights

`unsloth/Llama-3.1-8B-Instruct` is an ungated copy of Meta's `meta-llama/Llama-3.1-8B-Instruct` (gated), under the Llama 3.1 Community License. It needs no Hugging Face token, so no secret goes to the instance. `run-llama.sh` pins it to commit `4699cc75b550f9c6f3173fb80f4703b62d946aa5`.

## Run order

1. In `infra/ec2-gpu-box`:

   ```bash
   terraform plan -out=lab.tfplan -var lab=lab-02b -var root_volume_gb=200 -var availability_zone=us-east-1a
   terraform apply lab.tfplan
   ```

   Check the spot placement score for the zone first, as in lab 2. Auto-shutdown stays at 240 min.
2. Wait for the instance to be online in Systems Manager, then `./push.sh`.
3. `./phase.sh setup`, `./phase.sh cap`, `./phase.sh pool`, `./phase.sh llama`.
4. `./fetch.sh ../../results/lab-02b-fair-llama`.
5. `terraform destroy -var lab=lab-02b`, then `../../infra/verify-clean.sh`.

About 2 h at 0.62 to 0.68 USD/h spot in us-east-1: about 1.3 USD.

| Phase | Time, roughly |
| ----- | ------------- |
| setup | 10 min |
| cap | 25 min (two engine starts, two short ramps) |
| pool | 12 min |
| llama | 40 min (ramp, two GSM8K runs) |
| deploy, push, fetch, destroy | 20 min |

## Files

| File | Runs on | What |
| ---- | ------- | ---- |
| `lib.sh` | instance | lab 2's library, with results in `lab02b`, `MEM_FRACTION` for SGLang, the vLLM model-backend line in the start summary, and `ramp_load` (c = 16, 64, 128) |
| `run-*.sh` | instance | one phase each |
| `ssm.sh`, `push.sh`, `phase.sh`, `fetch.sh` | your machine | run commands and copy files over SSM, no inbound ports |

`quality.py` and `prompts.jsonl` come from `../lab-01-run2` through `push.sh`, as in lab 2.
