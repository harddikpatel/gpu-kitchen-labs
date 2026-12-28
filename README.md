# GPU Kitchen labs

Hands-on labs behind the blog series **The GPU Kitchen**: run an open LLM on one NVIDIA L4 GPU on AWS, measure what the GPU memory maths predicts, and load-test it.

| Post | Topic |
| ---- | ----- |
| [Your GPU Is a Kitchen](https://harddikpatel.medium.com/your-gpu-is-a-kitchen-gpu-basics-anyone-can-understand-61c24c32e791) | GPU basics |
| [Why AI Types One Word at a Time](https://harddikpatel.medium.com/why-ai-types-one-word-at-a-time-dddca55632bc) | Prefill, decode, KV cache, TTFT |
| [How Many People Can One GPU Serve?](https://harddikpatel.medium.com/how-many-people-can-one-gpu-serve-9f049b75ac3d) | GPU memory maths, checked against vLLM |

## What lab 01 builds

One `g6.xlarge` (NVIDIA L4, 24 GB) in the default VPC, running vLLM in Docker.

| Part | Setup |
| ---- | ------ |
| Access | AWS Systems Manager Session Manager only. No SSH key, no inbound port |
| IAM | Instance role with `AmazonSSMManagedInstanceCore` only |
| Instance | IMDSv2 required, encrypted gp3 root volume, deleted on termination |
| vLLM port | Bound to `127.0.0.1`, reached through SSM port forwarding |
| Cost guards | Spot by default, auto-shutdown after 240 min (`terminate`), `verify-clean.sh` after every destroy |
| Teardown | `terraform destroy` removes everything the stack created |

## Quick start

1. One-time setup: GPU quotas, Session Manager plugin, Terraform. See [SETUP.md](SETUP.md).
2. Launch, connect, run the lab and tear down: [labs/lab-01-ec2-vllm.md](labs/lab-01-ec2-vllm.md).
3. Session flow and cost guards for the stack: [infra/README.md](infra/README.md).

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

## Results from one run

Qwen2.5-7B-Instruct, BF16, vLLM v0.35.0, one L4 on-demand (0.8048 USD/h), 1,024 tokens in, 128 out.

| Concurrency | Output tok/s | TTFT p50 / p99 (ms) | USD per 1M output tokens |
| ----------- | ------------ | ------------------- | ------------------------ |
| 1 | 17 | 270 / 285 | 13.08 |
| 16 | 184 | 1,370 / 3,415 | 1.22 |
| 64 | 276 | 2,322 / 17,596 | 0.81 |

- KV cache: 71,680 tokens in 3.83 GiB, exactly 57,344 bytes per token as predicted by `2 x layers x kv_heads x head_dim x bytes`.
- AWQ 4-bit: KV cache 237,568 tokens, 568 output tok/s at concurrency 64 (0.39 USD per 1M).
- The session took about 54 minutes and cost about 0.72 USD.

- A second run on spot added concurrency 128, a quality check (30 own prompts and GSM8K) and an FP8 KV cache test. FP8 KV held 1.63 times the tokens and ran 46% faster at concurrency 64, but GSM8K fell from 73.6% to 1.2%.

Full tables and findings: [results/lab-01-results.md](results/lab-01-results.md). Raw output: [results/lab-01-7b/](results/lab-01-7b/) and [results/lab-01-run2/](results/lab-01-run2/). Run 2 scripts: [labs/lab-01-run2/](labs/lab-01-run2/).

## Layout

```
infra/ec2-gpu-box/   Terraform stack (IAM role, security group, GPU instance)
infra/verify-clean.sh  Read-only leftover check, plus EKS pre-destroy cleanup for later labs
labs/                Step-by-step lab guides
results/             Benchmark results and summaries
SETUP.md             One-time account and tool setup
```

Terraform state stays local and is git-ignored. Never commit `*.tfstate` or `*.tfplan`.
