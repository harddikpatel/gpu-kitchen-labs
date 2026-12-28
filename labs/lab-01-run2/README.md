# Lab 1 run 2: metrics under load, quality check, FP8 KV cache

Same box as lab 1 (g6.xlarge, Qwen2.5-7B, vLLM v0.35.0). Three phases, each with the same load ramp and quality checks.

| Phase | Server | Load ramp | Quality |
| ----- | ------ | --------- | ------- |
| bf16 | `Qwen/Qwen2.5-7B-Instruct` | c = 1, 4, 16, 64, 128 | 30 own prompts, GSM8K 250 |
| awq | `Qwen/Qwen2.5-7B-Instruct-AWQ` | same | same |
| fp8kv | BF16 weights, `--kv-cache-dtype fp8` | same | same |
| fp8kvs | BF16 weights, `--kv-cache-dtype fp8 --calculate-kv-scales` | none | same. vLLM v0.35 rejects the flag, so this phase stops after the start |

A sampler writes one CSV row every 2 s (`running`, `waiting`, `kv_perc`, GPU use, memory, power), and `marks-*.csv` records when each step starts and ends.

## Run order

1. `terraform plan -out lab.tfplan` and `terraform apply lab.tfplan` in `infra/ec2-gpu-box`.
2. Wait for the instance to be online in Systems Manager, then `./push.sh`.
3. `./phase.sh bf16`, `./phase.sh awq`, `./phase.sh fp8kv`.
4. `./fetch.sh ../../results/lab-01-run2`. It copies in 20 KB pieces over SSM, so about 3 MB takes about 25 min.
5. `terraform destroy` and `../verify-clean.sh`.

| File | Runs on | What |
| ---- | ------- | ---- |
| `lib.sh` | instance | server restart, sampler, bench, ramp, quality |
| `run-*.sh` | instance | one phase each |
| `quality.py`, `prompts.jsonl` | instance | 30 prompts at temperature 0; 23 scored by a fixed check, 7 for side-by-side review |
| `lmeval-freeze.txt` (written to the results) | instance | the dependency versions pip installed with `lm-eval[api]==0.4.13`. Only lm-eval itself is pinned, so install from this file (`pip install -r`) to repeat a run with the same versions |
| `ssm.sh`, `push.sh`, `phase.sh`, `fetch.sh` | your machine | run commands and copy files over SSM, no inbound ports |
| `mask.sh`, `mask.js` | your machine | hide IDs and IPs in terminal and console recordings |
| `shot-list.md` | | video plan |
