# Lab 01: vLLM on one EC2 GPU (g6.xlarge, NVIDIA L4 24 GB)

Serve a 7B model with vLLM, measure TTFT, TPOT and throughput, and compare the numbers with the GPU memory maths.

A g6.xlarge spot session costs a few USD. The Terraform stack in [infra/ec2-gpu-box](../infra/ec2-gpu-box/) is applied at the start of a session and destroyed at the end (step 9). The instance has no inbound ports and no public endpoint; you reach it only through SSM Session Manager.

vLLM changes quickly. Pin the image tag you use, write it down with your results, and check flags with `--help` for that version.

## 0. One-time setup (sandbox account)

- GPU quotas raised (G and VT on-demand `L-DB2E81BA` and spot `L-3819A6DF`): [SETUP.md](../SETUP.md) section 1.
- Session Manager plugin installed: [SETUP.md](../SETUP.md) section 2.
- `terraform init` run in `infra/ec2-gpu-box`: [SETUP.md](../SETUP.md) section 3.

```bash
export AWS_PROFILE=default REGION=us-east-1
cd infra/ec2-gpu-box
```

## 1. What the stack creates

| Resource | Why |
| -------- | --- |
| IAM role + instance profile, `AmazonSSMManagedInstanceCore` only | SSM can manage the instance; no other AWS access |
| Security group, egress only | No inbound port, so the model API is never public |
| g6.xlarge spot, latest DLAMI PyTorch 2.9 Ubuntu 24.04 (from SSM) | NVIDIA driver, CUDA, Docker and the container toolkit come preinstalled |
| 150 GB gp3 root, encrypted, deleted on terminate | Room for the image and model weights; nothing left behind |
| IMDSv2 required; user data: `shutdown -h +240`, `~/hf-cache`, `~/results` | Containers can't read instance credentials, and a forgotten box shuts down and terminates itself |

## 2. Launch

```bash
terraform plan -out lab.tfplan      # review: 6 to add
terraform apply lab.tfplan          # starts billing
IID=$(terraform output -raw instance_id)
aws ec2 wait instance-status-ok --region $REGION --instance-ids $IID
```

Short on spot capacity? Use `-var use_spot=false` (on-demand) or `-var availability_zone=us-east-1c`. For a newer DLAMI, pass `-var ami_ssm_parameter=<path from the DLAMI release notes>`.

## 3. Connect and check the GPU

```bash
$(terraform output -raw connect)
# on the instance:
sudo su - ubuntu
nvidia-smi          # expect 1x NVIDIA L4, about 23 GB usable
docker info | grep -i runtime
```

## 4. Start vLLM (OpenAI-compatible server)

```bash
VLLM_TAG=v0.35.0-x86_64   # tested tag, digest sha256:2bc6605f...; legacy entrypoints were removed in v0.37.0

docker run -d --name vllm --gpus all --ipc=host \
  -p 127.0.0.1:8000:8000 \
  -v ~/hf-cache:/root/.cache/huggingface \
  vllm/vllm-openai:$VLLM_TAG \
  --model Qwen/Qwen2.5-7B-Instruct \
  --max-model-len 8192 \
  --gpu-memory-utilization 0.90

docker logs -f vllm   # wait for "Application startup complete"
```

The port binds to 127.0.0.1 only. Qwen2.5 is Apache-2.0 and not gated, so you don't need a Hugging Face token.

## 5. Check the KV cache against your maths

```bash
docker logs vllm 2>&1 | grep -iE "kv cache|gpu blocks|maximum concurrency"
curl -s localhost:8000/v1/models | jq .
curl -s localhost:8000/v1/chat/completions -H 'Content-Type: application/json' \
  -d '{"model":"Qwen/Qwen2.5-7B-Instruct","messages":[{"role":"user","content":"Say hi"}],"max_tokens":20}' | jq .
```

Write down the KV cache tokens from the log next to your estimate (weights about 15 GB, KV about 56 KiB per token, whatever is left of 0.90 x 24 GB).

## 6. Experiments with `vllm bench serve`

The benchmark runs inside the container, so there is nothing extra to install:

```bash
bench() {  # $1 = run name, then extra flags
  name=$1; shift
  docker exec vllm vllm bench serve \
    --backend vllm --host localhost --port 8000 \
    --model Qwen/Qwen2.5-7B-Instruct \
    --dataset-name random \
    --save-result --result-dir /root/.cache/huggingface/results --result-filename $name.json \
    "$@"
}
```

Results land in `~/hf-cache/results/` on the host.

| Exp | What | Command | Expect |
| --- | ---- | ------- | ------ |
| E1 | Concurrency sweep | `for p in 1:20 4:40 16:160 64:256; do c=${p%:*}; bench e1-c$c --random-input-len 1024 --random-output-len 128 --num-prompts ${p#*:} --max-concurrency $c; done` | Throughput goes up, so do TTFT and TPOT; a knee where the KV cache fills |
| E2 | Prefill cost | `bench e2-in256 --random-input-len 256 --random-output-len 128 --num-prompts 200 --max-concurrency 16` and the same with `4096` | TTFT grows with input length |
| E3 | Prefix caching | `bench e3-prefix --random-prefix-len 512 --random-input-len 512 --random-output-len 128 --num-prompts 200 --max-concurrency 16`; restart the server with `--no-enable-prefix-caching` and repeat | Lower TTFT with caching on |
| E4 | Quantization | Restart with `--model Qwen/Qwen2.5-7B-Instruct-AWQ`, repeat E1 at c=16 and c=64 | More KV room, higher max concurrency; check output quality |
| E5 | Memory knobs | Restart with `--max-model-len 4096` and `--gpu-memory-utilization 0.80` / `0.95` | Logged KV capacity changes the way your maths predicts |

To restart: `docker rm -f vllm`, then step 4 with the new flags.
Flag names change between vLLM versions, so run `docker exec vllm vllm bench serve --help` first.

## 7. Watch metrics under load

Open a second SSM session while E1 runs at c=64:

```bash
nvidia-smi dmon -s um          # SM util + memory
watch -n2 "curl -s localhost:8000/metrics | grep -E 'num_requests_(running|waiting)|kv_cache_usage_perc|time_to_first_token_seconds_(sum|count)'"
```

GPU utilization sits near 100% at every load level, so it tells you little. The waiting queue and KV cache usage show when the server is really saturated, and they are the signals to autoscale on.

For local browser access, forward the port:

```bash
$(terraform output -raw port_forward)   # run in infra/ec2-gpu-box on your machine
```

## 8. Cost per 1M output tokens

```
cost_per_1M = hourly_price_usd / (output_tokens_per_s * 3600) * 1,000,000
```

Use the spot price you paid (`aws ec2 describe-spot-price-history --instance-types g6.xlarge --product-descriptions "Linux/UNIX" --max-items 3 --region $REGION`) and the E1 output throughput at each concurrency.

Copy the results to your machine before teardown (print them on the instance and copy the text out through the session), or push them to a private S3 bucket in the sandbox account.

## 9. Teardown (every session)

```bash
cd infra/ec2-gpu-box
terraform destroy                   # removes instance, role, security group
../verify-clean.sh                  # expect "CLEAN", exit 0
```

If the box shut itself down after 240 minutes, the instance is already terminated. Run `destroy` anyway to remove the role and security group.

## Notes from the first test (Qwen2.5-0.5B)

- Spot: there was no g6.xlarge capacity in us-east-1b, and placement scores were 1 to 2 out of 10 in every us-east-1 AZ. Check before a session with `aws ec2 get-spot-placement-scores --region us-east-1 --instance-types g6.xlarge --target-capacity 1 --single-availability-zone --region-names us-east-1`. If the score is low, apply with `-var use_spot=false`.
- Tested tag: `VLLM_TAG=v0.35.0-x86_64` (digest `sha256:2bc6605febd23ee04e059289f098f85346c403fb43c674df16279ed1aeb7d9ff`). The image pull takes about 5 min on first start.
- Qwen2.5-0.5B baseline (input 512, output 128, concurrency 16): 2,162 output tok/s, TTFT p50 94 ms, TPOT 6.1 ms.
- `terraform destroy` waits about 7 min while the GPU instance shuts down.

## Notes from the Qwen2.5-7B run (steps 4 to 9)

- Results are in [results/lab-01-results.md](../results/lab-01-results.md) and [results/lab-01-7b/](../results/lab-01-7b/). It ran on-demand, took about 54 min and cost about 0.72 USD.
- The 7B server took about 5.5 min to start the first time (image pull 5 min, 15 GB download, 82 s to load the weights). Later restarts with cached files took 2 to 4 min.
- vLLM logged a KV cache of 71,680 tokens (3.83 GiB) against my estimate of about 77,400. Bytes per token matched exactly (57,344).
- `aws ssm send-command` with `AWS-RunShellScript` runs commands with `sh`, not bash, so `source` and shell functions fail (`source: not found`). Upload a script and run it with `bash script.sh`.
- `get-command-invocation` returns at most 24,000 characters of output. For bigger files, copy them in several small commands, print a compact summary (like `summary.json` here), or use S3.
- E1 with 200 prompts at c=1 takes about 20 min for the 7B model (TPOT 57 ms x 128 tokens per request). About 10 prompts per step is enough for c=1 and c=4.
- `--no-enable-prefix-caching` works on `v0.35.0`, and `Qwen/Qwen2.5-7B-Instruct-AWQ` loads without extra flags.

## Recording your own results

| Exp | Setting | TTFT p50 / p95 (ms) | TPOT p50 (ms) | Output tok/s | Req/s | Cost per 1M tok |
| --- | ------- | ------------------- | ------------- | ------------ | ----- | --------------- |
| E1 | c=1 | | | | | |
| E1 | c=4 | | | | | |
| E1 | c=16 | | | | | |
| E1 | c=64 | | | | | |

Also write down the vLLM image tag, the model, the KV cache tokens (logged and estimated) and the spot price.

## Sources

- DLAMI PyTorch 2.9 Ubuntu 24.04 (SSM parameter): https://docs.aws.amazon.com/dlami/latest/devguide/aws-deep-learning-x86-gpu-pytorch-2.9-ubuntu-24-04.html
- G6 specs (L4, 24 GB): https://aws.amazon.com/ec2/instance-types/accelerated-computing/
- EC2 quotas and increases: https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/ec2-on-demand-instances.html
- vLLM `bench serve`: https://docs.vllm.ai/en/stable/cli/bench/serve/
- vLLM benchmarking: https://docs.vllm.ai/en/stable/benchmarking/cli/
