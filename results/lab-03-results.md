# Lab 03 results: vLLM and SGLang on EKS, GPU nodes from zero with Karpenter

Qwen2.5-7B-Instruct served on an EKS cluster where the GPU node exists only while a model pod runs. Karpenter starts a g6.xlarge when a pod asks for a GPU and removes it when the pod is gone. Run kit: [labs/lab-03-eks-karpenter/](../labs/lab-03-eks-karpenter/). Raw output: [labs/lab-03-eks-karpenter/results/](../labs/lab-03-eks-karpenter/results/).

## Setup

| Item | Value |
| ---- | ----- |
| Cluster | EKS 1.37, us-east-1, public subnets, no NAT, API endpoint limited to one /32. Stack: [infra/eks-gpu/](../infra/eks-gpu/) |
| System node | 1x t3.medium, AL2023, runs Karpenter, CoreDNS and the benchmark clients |
| GPU node | g6.xlarge (1x NVIDIA L4), AL2023, from Karpenter 1.16.0, spot or on-demand, whichever Karpenter picks |
| Add-ons | NVIDIA device plugin 0.20.2, dcgm-exporter 4.10.0 |
| Model | `Qwen/Qwen2.5-7B-Instruct` at `a09a3545`, BF16, 15.24 GB |
| Engines | vLLM `v0.35.0-x86_64` (`sha256:2bc6605f...d9ff`), SGLang `v1.0.1` (`sha256:a5e89fd8...1850`), same digests as labs 1 and 2 |
| Model copy in S3 | 14 files, copied by a Job on the system node in about 4 min; vLLM reads it with `--load-format runai_streamer`, concurrency 16, Pod Identity for access |
| Session | 08:25 to 10:15 UTC, 1 h 50 min: apply 12 min, runs 08:44 to 09:54, cleanup and destroy 09:54 to 10:15. About 0.95 USD before tax (see Cost). `terraform destroy` removed 75 resources and `verify-clean.sh` came back CLEAN |

## Runs

| Run | What | Node |
| --- | ---- | ---- |
| 1 | Cold start, vLLM, model from Hugging Face | on-demand, us-east-1a |
| 2 | Wait until Karpenter removes the GPU node | |
| 3 | Cold start, vLLM, model from S3 | spot, us-east-1a |
| 4 | vLLM from S3 on the same node, `vllm bench serve` c=16 | same spot node |
| 5 | SGLang without and with `--enable-mixed-chunk`, AIPerf c=16, 64, 128 | same spot node |

Spot placement scores were 1 or 2 before the session, so on-demand was expected. Karpenter got on-demand for run 1 and spot (0.6197 USD/h at that time) from run 3 onwards.

## Cold start: where the time goes

| Step | Run 1, Hugging Face | Run 3, S3 streamer |
| ---- | ------------------- | ------------------ |
| Scale to 1 to NodeClaim created | 12 s | 3 s |
| NodeClaim created to EC2 launched | 2 s | 2 s |
| Launched to node registered | 28 s | 27 s |
| Registered to GPU advertised | 20 s | 21 s |
| Image pull (10.0 GB) | 178 s | 244 s (see note) |
| Container start to Ready | 182 s | **96 s** |
| of which vLLM weight load | 110.5 s | **25.6 s** |
| **Total, scale to 1 to Ready** | **422 s** | **393 s** |

Note on run 3: the first image pull failed after about 55 s with `failed to rebase layer ... context canceled`. The kubelet retried and the second pull took 2m55s, the same as run 1. Without the failed try, run 3 would be about 327 s. That number is worked out, not measured. I kept the run as it is, because a failed pull can happen on any cold start.

Karpenter itself is fast: about 50 s from NodeClaim to a node that advertises a GPU, both times. The image pull and the model load are the big parts.

The S3 streamer cut the model part from 182 s to 96 s. The weight load alone went from 110.5 s to 25.6 s. vLLM logged the same `Resolved architecture: Qwen2ForCausalLM` in both runs, so the faster load is not from a different model path.

After the streamer, the image pull is the largest step left (about 3 min for 10 GB). SOCI or a node image with the vLLM image already on it is the next thing to try.

### Against the 2-minute Spot notice

| Case | Time to Ready |
| ---- | ------------- |
| New node, model from Hugging Face | 422 s |
| New node, model from S3 | 393 s (about 327 s with a clean pull) |
| Same node, image cached, model from S3 (run 4) | about 97 s (scale to 1 at 09:06:54 UTC, Ready at 09:08:31, see `run4-console.txt`) |
| Spot interruption notice | 120 s |

A replacement on a new node takes 3 to 3.5 times the Spot notice. Only a warm node with the image already pulled comes back inside the 2 minutes. If the service must stay up through a Spot interruption, it needs a second replica or spare warm capacity. A faster cold start alone won't do it.

### Removing the node

Run 2 took 474 s from "scale to 0" until the node was gone. Karpenter did its part quickly: the node was empty, drained and the EC2 termination was sent 1m14s after the pod left (consolidateAfter 1m). The rest was EC2 `shutting-down`, about 6 min. AWS doesn't bill an instance in `shutting-down`, so this costs nothing, but the next true cold start has to wait for it.

## vLLM on EKS against EC2 (run 4)

Same GPU, image, model and load shape as lab 1 E1 c=16 (1,024 in, 128 out, 160 prompts):

| Metric | Lab 3, EKS | Lab 1, EC2 |
| ------ | ---------- | ---------- |
| Output tok/s | 169 | 184 |
| TPOT p50 | 83.0 ms | 79.7 ms |
| TTFT p50 | 1,501 ms | 1,370 ms |
| TTFT tail | p99 3,978 ms | p95 3,415 ms |
| Failed requests | 0 | 0 |

EKS came out about 8% slower. Two likely reasons, neither proven: lab 1 ran c=1 and c=4 first with the same seed, so its c=16 step got more prefix-cache hits, and run 4 started on a pod that had just come up. The benchmark ran inside the vLLM pod, so the cluster network isn't part of this gap.

## SGLang mixed chunk (run 5)

AIPerf 0.15.0 from a Job on the system node, through the cluster Service, 1,024 in, 128 out. Every request succeeded.

| c | Base tok/s | Mixed tok/s | TTFT p50 / p95 base (ms) | TTFT p50 / p95 mixed (ms) | ITL p50 base (ms) | ITL p50 mixed (ms) |
| - | ---------- | ----------- | ------------------------ | ------------------------- | ----------------- | ------------------ |
| 16 | 147 | 147 | 3,530 / 12,021 | 2,915 / 11,990 | 75.9 | 75.8 |
| 64 | 266 | 274 | 9,527 / 28,099 | **4,507 / 14,395** | 132.6 | 187.4 |
| 128 | 274 | 274 | 37,476 / 56,371 | 32,790 / 42,815 | 139.8 | 191.1 |

At c=64 the flag halves TTFT (p50 9.5 s to 4.5 s, p95 28.1 s to 14.4 s), and ITL p50 goes up 41% (133 to 187 ms). That is the trade the flag makes: prefill chunks ride along in decode steps, so new requests start sooner and running requests get each token a bit later. Throughput stays the same, because the L4 is already full at c=64.

Against lab 2b at c=64 (EC2, client on localhost, so a loose comparison):

| | vLLM, lab 02 | SGLang, lab 2b pool phase | SGLang mixed, lab 3 |
| --- | --- | --- | --- |
| TTFT p50 | 3.1 s | 9.0 s | 4.5 s |
| ITL p50 | 208.4 ms | 145.8 ms | 187.4 ms |
| Throughput | 263 tok/s | 276 tok/s | 274 tok/s |

With mixed chunk on, SGLang moves most of the way to vLLM's shape: TTFT near vLLM's, ITL between the two. This lab had no batch-size sampler, so the "more requests running" part is inferred from TTFT and ITL, not measured.

## Problems found and fixed

| Problem | Cause | Fix |
| ------- | ----- | --- |
| SGLang pod in CrashLoopBackOff: `Invalid value for SGLANG_PORT: "tcp://172.20.206.31:8000"` | The Service is named `sglang`, so Kubernetes injects `SGLANG_PORT=tcp://...` into the pod. SGLang 1.0.1 reads `SGLANG_PORT` as its own setting | `enableServiceLinks: false` in the pod spec |
| SGLang pod never Ready, startup probe `context deadline exceeded` | SGLang's `/health` runs a 1-token generation and answers in 1.00 s every time; the probe default timeout is 1 s | `timeoutSeconds: 5` on the startup and readiness probes |
| Run 3 image pull failed once | `failed to rebase layer ... context canceled` during unpack | None needed, the kubelet retry worked. Logged in run 3 |
| Node removal took 474 s | EC2 `shutting-down` took about 6 min | None; not billed |

Both SGLang fixes are in [sglang.yaml](../labs/lab-03-eks-karpenter/sglang.yaml). The vLLM Services are named `vllm-hf` and `vllm-s3`, so they inject `VLLM_HF_PORT` and `VLLM_S3_PORT`, not the `VLLM_PORT` that vLLM reads.

## Cost

Worked out from the times in the logs and the list prices, not from the bill.

| Item | Time | Rate (USD/h) | USD |
| ---- | ---- | ------------ | --- |
| EKS control plane | about 1.7 h | 0.10 | 0.17 |
| t3.medium system node | about 1.6 h | 0.0416 | 0.07 |
| g6.xlarge on-demand (run 1) | 08:44 to 08:53, 9 min | 0.8048 | 0.12 |
| g6.xlarge spot (runs 3 to 5) | 09:00 to 09:55, 55 min | 0.6197 | 0.57 |
| Public IPv4, S3, EBS | | | about 0.03 |
| **Total** | | | **about 0.95**, about 1.12 with 18% tax |

The README estimate was 1.60 to 1.80 USD. The session was shorter than planned, and Karpenter got spot for most of the GPU time. The GPU node ran only while a model pod ran, about 1 h 4 min of the 1 h 50 min.

## Cleanup notes

- The pre-destroy step waited about 7 min for the spot instance to leave `shutting-down`.
- Karpenter launches each node with an `instant` EC2 fleet and never deletes the record. After the destroy, `verify-clean.sh` listed 3 such fleets and 1 closed spot request, all without cost. The fleets were deleted by hand, and the script now skips `instant` fleets without running instances and `closed` or `cancelled` spot requests.

## Answers to the lab questions

1. **Cold start time and the biggest step.** 393 to 422 s from "scale to 1" to Ready. Karpenter plus EC2 took about 50 s. The biggest step was the model load from Hugging Face (182 s) in run 1, and the image pull (about 3 min) once the model came from S3.
2. **S3 streamer against Hugging Face.** Yes. Container start to Ready went from 182 s to 96 s, and vLLM's weight load from 110.5 s to 25.6 s.
3. **vLLM on EKS against EC2.** About 8% lower throughput at c=16 (169 against 184 tok/s) and TPOT 83.0 against 79.7 ms. Close, but not equal, and the cause isn't proven.
4. **Does `--enable-mixed-chunk` close the gap to vLLM?** Mostly, for TTFT: at c=64 SGLang's TTFT p50 drops from 9.5 s to 4.5 s, near vLLM's 3.1 s in lab 02. ITL rises from 133 to 187 ms, so SGLang gives up part of its ITL lead. Throughput doesn't change.

## Raw files

| File | What |
| ---- | ---- |
| `coldstart-hf-*.txt`, `coldstart-hf-*-vllm.log` | Run 1 timings and vLLM start log |
| `coldstart-s3-*.txt`, `coldstart-s3-*-vllm.log` | Run 3 timings and vLLM start log |
| `bench-s3-c16-*.txt` | Run 4, `vllm bench serve` output |
| `sglang-mixed-*.txt`, `sglang-mixed-*-start-*.log` | Run 5 AIPerf summary and SGLang start logs |
| `cluster-logs-20270101/` | Karpenter controller log, cluster events, NodeClaim and NodeClass objects, Helm releases, nodes, the run 5 log and the run consoles. Account ID and home IP are masked |

The full AIPerf Job logs are not kept: the pre-destroy step deleted namespace `lab03` before they were copied. The per-step summary lines are in `sglang-mixed-*.txt`.
