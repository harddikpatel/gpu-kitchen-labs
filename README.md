# GPU Kitchen labs

Reproducible benchmarks for single-GPU LLM inference on AWS. Each lab provisions one GPU instance with Terraform, serves `Qwen/Qwen2.5-7B-Instruct` with a pinned inference engine, measures capacity, latency, throughput, cost and answer quality, and tears everything down.

The labs back the blog series **The GPU Kitchen** (links at the end).

## Labs

| Lab | Instance and GPU | Engine | Question | Results |
| --- | ---------------- | ------ | -------- | ------- |
| 01 | `g6.xlarge`, L4 24 GB | vLLM v0.35.0 | Does the KV cache memory model match the engine? Where does one L4 saturate, and what does 1M tokens cost? | [lab-01-results.md](results/lab-01-results.md) |
| 01 run 2 | `g6.xlarge`, L4 24 GB, spot | vLLM v0.35.0 | Load to c=128, quality gate (GSM8K, own prompts), AWQ and FP8 KV cache | [lab-01-results.md](results/lab-01-results.md#run-2-load-up-to-128-quality-check-fp8-kv-cache) |
| 01b | `g6e.xlarge`, L40S 48 GB | vLLM v0.35.0 and v0.36.0 | Same kit on 2.9x the memory bandwidth; FP8 weights; root cause of the FP8 KV collapse | [lab-01b-results.md](results/lab-01b-results.md) |
| 02 | `g6.xlarge`, L4 24 GB, spot | vLLM v0.35.0 vs SGLang v1.0.1 | Engine comparison at default settings (KV pools 71,680 vs 66,853 tokens): latency, throughput, prefix caching, quality, FP8 KV | [lab-02-results.md](results/lab-02-results.md) |
| 02b | `g6.xlarge`, L4 24 GB, on-demand | vLLM v0.35.0 vs SGLang v1.0.1; Llama 3.1 8B | Engine gap at an equal batch cap and an equal KV pool; a model with 2.3x the KV per token; FP8 KV on a second model | [lab-02b-results.md](results/lab-02b-results.md) |

## Key findings

| Topic | Finding | Source |
| ----- | ------- | ------ |
| KV cache sizing | 57,344 bytes per token (`2 x layers x kv_heads x head_dim x bytes`) matched vLLM exactly on both GPUs. L4: 71,680 tokens. L40S: 447,488 tokens (6.2x for 2x the memory, because the weights are a fixed 14.3 GiB). Llama 3.1 8B: 131,072 bytes per token, 26,112 tokens on L4, about 22 requests at once, throughput flat at 165 tok/s from c=16 | Lab 01, 01b, 02b |
| Decode is bandwidth bound | TPOT at c=1 sits near weight bytes / memory bandwidth: bf16 56.8 ms on L4, 20.5 ms on L40S; AWQ 19.1 ms and 7.8 ms | Lab 01, 01b |
| Saturation | bf16 on L4 peaks at about 264 to 276 tok/s at c=64; c=128 only adds queueing. L40S peaks at c=128 (1,581 tok/s) | Lab 01, 02, 01b |
| Cost per 1M output tokens | bf16 at c=64: 0.80 USD on L4 vs 0.44 USD on L40S (on-demand). Lowest measured: FP8 weights on L40S at c=128, 0.25 USD | Lab 01, 01b |
| Weight quantization | AWQ: 3.3x the KV pool on L4, 2.7x faster at c=1, GSM8K within about 3 points of bf16. FP8 weights on L40S: GSM8K 71.2% vs 72.4% bf16 | Lab 01, 01b |
| FP8 KV cache | GSM8K collapses to 0.4% to 2.4% on Qwen2.5-7B, with or without calibrated scales, on vLLM v0.35 and v0.36 and on SGLang v1.0.1. Clipping, attention kernels, CUDA graphs and the engine are ruled out. Keeping layer 0 in BF16 (`--kv-cache-dtype-skip-layers 0`) restores GSM8K to 72.0% with 1.57x the BF16 KV pool. Llama 3.1 8B with FP8 KV keeps its score (84.0% vs 82.4% BF16), so the collapse is specific to Qwen2.5-7B | Lab 01, 01b, 02, 02b |
| vLLM vs SGLang (L4, bf16) | Throughput within 5%. SGLang: lower ITL under load (131 vs 208 ms at c=64), higher TTFT (9.0 vs 3.1 s p50). The gap follows the average batch: SGLang keeps fewer requests running (33 vs 49 at c=64), and still does with an equal cap of 48 or an equal KV pool. Prefix caching: about 5x throughput on both. GSM8K equal within error | Lab 02, 02b |
| Quality gate | Every speed or memory change is checked with GSM8K (250 questions) and 30 own prompts. The FP8 KV result passed every speed test and failed every quality test | All |

## Architecture

```
laptop --(AWS SSM: commands, port forward)--> EC2 GPU instance (default VPC)
                                              |- Docker: vLLM or SGLang on 127.0.0.1:8000
                                              |- AIPerf / vllm bench serve, lm-eval
                                              '- results -> fetched over SSM
```

| Control | Implementation |
| ------- | -------------- |
| Access | SSM Session Manager only. No SSH key, no inbound security group rule |
| IAM | Instance role with `AmazonSSMManagedInstanceCore` only |
| Instance | IMDSv2 required, encrypted gp3 root volume, deleted on termination |
| Engine endpoint | Bound to `127.0.0.1`; reached through SSM port forwarding |
| Supply chain | Engine images pinned by tag and digest; Python tools pinned and frozen per run |
| Cost | Spot by default, OS-level auto-shutdown (default 240 min), `verify-clean.sh` after every destroy |
| State | Local Terraform state, git-ignored |

## Method

| Item | Setting |
| ---- | ------- |
| Model | `Qwen/Qwen2.5-7B-Instruct` (BF16), `Qwen/Qwen2.5-7B-Instruct-AWQ`, `RedHatAI/Qwen2.5-7B-Instruct-FP8-dynamic` |
| Load | 1,024 input / 128 output tokens, concurrency 1 to 256; shared 2,000-token system prompt for the prefix test |
| Clients | `vllm bench serve` (labs 01, 01b), AIPerf 0.15.0 (lab 02) |
| Quality | lm-eval 0.4.13, GSM8K 250 questions, 5-shot, flexible-extract, seed 1234; 30 own prompts at temperature 0 |
| Telemetry | Engine Prometheus metrics (running, queued, KV usage) and `nvidia-smi` sampled every 2 s |
| Cost | Output tokens only, at the hourly price of the instance used |

## Quick start

1. One-time setup (GPU quotas, Session Manager plugin, Terraform): [SETUP.md](SETUP.md).
2. Stack and session flow: [infra/README.md](infra/README.md).
3. Lab guides: [lab 01](labs/lab-01-ec2-vllm.md), [lab 01 run 2](labs/lab-01-run2/README.md), [lab 01b](labs/lab-01b-g6e/README.md), [lab 02](labs/lab-02-sglang/README.md), [lab 02b](labs/lab-02b-fair-llama/README.md).

```bash
cd infra/ec2-gpu-box
terraform init
terraform plan -out=lab.tfplan      # expect 6 to add
terraform apply lab.tfplan          # billing starts
$(terraform output -raw connect)    # shell on the instance through SSM
# ... lab work ...
terraform destroy                   # billing stops
../verify-clean.sh                  # expect "CLEAN", exit 0
```

Use a sandbox AWS account. Set `AWS_PROFILE` and `-var aws_profile=...` if you don't use the `default` profile.

Variables of `infra/ec2-gpu-box`. Pass the same `-var` flags to `plan` and `destroy`.

| Variable | Default | Labs set |
| -------- | ------- | -------- |
| `aws_profile` | `default` | your sandbox profile |
| `region` | `us-east-1` | |
| `availability_zone` | `us-east-1b` | the AZ with spot capacity, e.g. `us-east-1a` (`us-east-1e` has no g6) |
| `lab` | `lab-01` | `lab-01b`, `lab-02` (names and the `lab` tag) |
| `instance_type` | `g6.xlarge` | `g6e.xlarge` for lab 01b |
| `use_spot` | `true` | `false` for on-demand when spot capacity is short |
| `root_volume_gb` | `150` | `200` for labs 01b and 02 (more models and images than fit in 150) |
| `auto_shutdown_minutes` | `240` | 30 to 720; the instance terminates after this time |

Example, lab 02:

```bash
terraform plan -out=lab.tfplan -var lab=lab-02 -var root_volume_gb=200 -var availability_zone=us-east-1a
terraform destroy -var lab=lab-02 -var root_volume_gb=200 -var availability_zone=us-east-1a
```

## Cost

| Lab | Duration | Cost |
| --- | -------- | ---- |
| 01 | about 54 min, on-demand | about 0.72 USD |
| 01 run 2 | about 1.7 h, spot | about 1.1 USD |
| 01b | about 2.1 h, on-demand | about 3.9 USD |
| 02 | about 3.4 h, spot | about 2.2 USD |
| 02b | about 1.75 h, on-demand | about 1.45 USD |

## Repository layout

```
infra/ec2-gpu-box/     Terraform stack: IAM role, security group, GPU instance
infra/verify-clean.sh  Read-only leftover check after destroy
labs/                  Run kits per lab (instance scripts and SSM wrappers)
results/               Raw output and one results file per lab
SETUP.md               One-time account and tool setup
```

Never commit `*.tfstate` or `*.tfplan`.

## Scripts

The instance has no inbound port and no SSH key, so every lab drives it through SSM. Each lab folder carries the same small set of scripts, copied and adjusted per lab, so a kit can be read and run on its own.

Same in every lab folder:

| Script | Runs on | What it does | Why it exists |
| ------ | ------- | ------------ | ------------- |
| `ssm.sh <timeout> <commands>` | laptop | Runs shell commands on the instance with `AWS-RunShellScript` and prints the output | One way in without SSH; finds the instance from Terraform output or its Name tag, and stops unless exactly one is running |
| `push.sh` | laptop | Copies the run kit to `/home/ubuntu/<lab>` on the instance | Send-command has no file copy, so the kit goes over as base64 text |
| `phase.sh <phase>` | laptop | Runs one `run-<phase>.sh` on the instance and waits for it | A lab runs in phases of 10 to 30 min; a failed phase can be rerun alone |
| `lib.sh` | instance | Shared functions: start vLLM or SGLang, wait until ready, sampler, `bench`, `ramp`, `prefix`, `quality` | Every phase uses the same image digests, load steps and checks |
| `run-*.sh` | instance | One phase each: start an engine with one setting, run the load steps and quality checks | One file per question keeps each run easy to repeat |
| `fetch.sh <local-dir>` | laptop | Copies the results folder off the instance in 20 KB base64 chunks | `get-command-invocation` returns at most 24,000 characters |

Shared and lab-specific:

| Script | What it does |
| ------ | ------------ |
| `infra/verify-clean.sh` | Read-only check after `terraform destroy`: lists anything left in AWS, exit 1 if something is found |
| `labs/lab-01-run2/quality.py` | 30 own prompts at temperature 0, answers scored with a fixed check; used by all later labs |
| `labs/lab-01-run2/panel.sh`, `mask.sh`, `mask.js` | Recording helpers: live queue and GPU panel, and masking of account IDs, resource IDs and IPs |
| `labs/lab-01b-g6e/calib.py` | Computes FP8 KV cache scales with llm-compressor and saves a model copy with them |
| `labs/*/run-setup.sh` (labs 02, 02b) | Python venvs for AIPerf and lm-eval, version freezes, image pulls |

## Related writing

| Post | Topic |
| ---- | ----- |
| [Your GPU Is a Kitchen](https://harddikpatel.medium.com/your-gpu-is-a-kitchen-gpu-basics-anyone-can-understand-61c24c32e791) | GPU basics |
| [Why AI Types One Word at a Time](https://harddikpatel.medium.com/why-ai-types-one-word-at-a-time-dddca55632bc) | Prefill, decode, KV cache, TTFT |
| [How Many People Can One GPU Serve?](https://harddikpatel.medium.com/how-many-people-can-one-gpu-serve-9f049b75ac3d) | GPU memory maths, checked against vLLM |
| [Smaller Jars, Faster Answers](https://harddikpatel.medium.com/smaller-jars-faster-answers-quantization-on-one-gpu-f07033ca7d54) | Weight and KV cache quantization |
| [What Happens When 128 People Ask One GPU at Once](https://harddikpatel.medium.com/what-happens-when-128-people-ask-one-gpu-at-once-be90ffcfeaef) | Lab 1 load test: cost per 1M words, queue vs GPU use, FP8 KV cache fix |
