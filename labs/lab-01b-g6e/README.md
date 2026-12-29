# Lab 1b: the lab 1 run kit on a g6e.xlarge (L40S, 48 GB)

Same model (Qwen2.5-7B), same vLLM (v0.35.0, pinned by digest), same load ramp and quality checks as [lab 1 run 2](../lab-01-run2/README.md), on a GPU with twice the memory and about 2.9 times the memory bandwidth (864 GB/s against 300 GB/s).

## Questions

1. How many more KV tokens fit? On paper: about 44.7 GiB x 0.90 - 14.3 GiB weights - about 1.5 GiB = about 24 GiB, so about 450,000 tokens, against 71,680 on the L4.
2. How fast is one word at c=1? Floor: BF16 15.2 GB / 864 GB/s = about 17.6 ms; AWQ 5.67 GB / 864 GB/s = about 6.6 ms.
3. Is the cost per 1M tokens lower than on the L4, at 2.3 times the hourly price?
4. Does AWQ still slow down at c=128, and does `--max-num-seqs 64` change that?
5. Do calibrated FP8 KV scales keep the GSM8K score? And was the lab 1 drop clipping: do some layers have keys above 448, the largest e4m3 value, so that a scale of 1.0 cuts them off?
6. What do FP8 weights do to speed and quality?

## Phases

| Phase | Server | Load | Quality |
| ----- | ------ | ---- | ------- |
| bf16 | `Qwen/Qwen2.5-7B-Instruct` | c = 1, 4, 16, 64, 128, 256 | 30 own prompts, GSM8K 250 |
| awq | `Qwen/Qwen2.5-7B-Instruct-AWQ` | same | same |
| awq-seq64 | AWQ, `--max-num-seqs 64` | c = 64, 128 | none |
| fp8w | `RedHatAI/Qwen2.5-7B-Instruct-FP8-dynamic` (FP8 weights and activations) | same as bf16 | same |
| calib | llm-compressor 0.16.0 computes FP8 KV scales for the BF16 model (512 ultrachat samples) and saves the result to `hf-cache/Qwen2.5-7B-Instruct-FP8-KV`; writes each layer's `k_scale` and `v_scale` to `kv-scales.csv` | none | none |
| fp8kv-cal | the calibrated copy, `--kv-cache-dtype fp8` | same as bf16 | same |
| fp8kv | BF16, `--kv-cache-dtype fp8`, no scales (control, as in lab 1) | none | same |
| fp8kv-e5m2 | BF16, `--kv-cache-dtype fp8_e5m2`, no scales | none | same |

How to read the clipping test:

| fp8kv-e5m2 | fp8kv-cal | Reading |
| ---------- | --------- | ------- |
| recovers | recovers | clipping: e5m2 reaches about 57,344 without scales, and `kv-scales.csv` shows layers with `k_scale` above 1 |
| stays low | recovers | range alone does not explain it; the scales fix it anyway |
| stays low | stays low | per-tensor scales are not enough; try per-head scales (`strategy="attn_head"`) |

No public Qwen2.5-7B-Instruct checkpoint has KV scales, and vLLM v0.35 rejects `--calculate-kv-scales`, so the calib phase makes one. If llm-compressor rejects a recipe with only `kv_cache_scheme`, use the recipe from the vLLM docs, which also adds an FP8 scale for the queries (`targets=["Qwen2Attention"]`).

## Run order

Run the phases in this order: `bf16` installs lm-eval for the others, and `calib` must come before `fp8kv-cal`. If the server does not start with `fp8_e5m2`, that phase stops and the rest go on.

1. In `infra/ec2-gpu-box`:

   ```bash
   terraform plan -var lab=lab-01b -var instance_type=g6e.xlarge -var use_spot=false \
     -var auto_shutdown_minutes=300 -var root_volume_gb=200 -out lab.tfplan
   terraform apply lab.tfplan
   ```

   On-demand, because the spot placement score for g6e.xlarge was 1 in every us-east-1 zone. The instance terminates itself after 300 min. The root disk is 200 GB: four models, the vLLM image and the llm-compressor venv do not fit well in 150 GB.
2. Wait for the instance to be online in Systems Manager, then `./push.sh`.
3. `./phase.sh bf16`, `./phase.sh awq`, `./phase.sh awq-seq64`, `./phase.sh fp8w`, `./phase.sh fp8kv`, `./phase.sh fp8kv-e5m2`, `./phase.sh calib`, `./phase.sh fp8kv-cal`.
4. `./fetch.sh ../../results/lab-01b-g6e`.
5. `terraform destroy` with the same `-var` flags, then `../../infra/verify-clean.sh`.

About 2.7 to 3.2 h at 1.861 USD/h on-demand in us-east-1: about 5 to 6 USD. Destroy by the 3.5 h mark at the latest; if phases are still running then, drop `fp8w` and keep the clipping test.

## Files

| File | Runs on | What |
| ---- | ------- | ---- |
| `lib.sh` | instance | server restart, sampler, bench, ramp (now up to c=256), quality |
| `run-*.sh` | instance | one phase each |
| `calib.py` | instance | FP8 KV scale calibration with llm-compressor |
| `ssm.sh`, `push.sh`, `phase.sh`, `fetch.sh` | your machine | run commands and copy files over SSM, no inbound ports |

`quality.py` and `prompts.jsonl` are taken from `../lab-01-run2` by `push.sh`, so both runs use the same checks. `lmeval-freeze.txt` and `llmc-freeze.txt` in the results record the versions pip installed.
