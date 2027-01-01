# Lab 3: vLLM on EKS, GPU nodes from zero with Karpenter

The EC2 labs kept one GPU box running. Here the GPU node exists only while a vLLM pod needs it. Karpenter launches a g6.xlarge when the pod is created and removes it about a minute after the pod is gone. The lab measures what that costs in startup time, and how much of it a faster model load saves.

## Questions

1. From "scale to 1" to "Ready", how long does a cold start take, and which step is the biggest: launching the instance, the image pull, or the model load?
2. Does streaming the weights from S3 with the Run:ai Model Streamer load faster than a download from Hugging Face?
3. Once the pod is up, is vLLM on EKS as fast as on the EC2 box (same GPU, image and model)?
4. In lab 2b SGLang ran fewer requests at once than vLLM at c=64 and c=128, and a larger KV pool did not help. Does `--enable-mixed-chunk` (prefill and decode in one batch, as vLLM does by default) close that gap?

## What runs where

| Part | Where | Version |
| ---- | ----- | ------- |
| EKS cluster | [infra/eks-gpu](../../infra/eks-gpu/) | Kubernetes 1.37 |
| System node: Karpenter, CoreDNS, add-ons | managed node group, 1 x t3.medium | AL2023 |
| GPU node | Karpenter NodePool `gpu`, g6.xlarge only, spot first, on-demand if spot is short | AL2023 NVIDIA |
| Karpenter | [install.sh](install.sh), Helm | 1.16.0 |
| NVIDIA device plugin | install.sh, Helm, GPU nodes only | 0.20.2 |
| dcgm-exporter (GPU metrics) | install.sh, Helm, GPU nodes only | 4.10.0 |
| vLLM | [vllm-hf.yaml](vllm-hf.yaml), [vllm-s3.yaml](vllm-s3.yaml) | v0.35.0, same digest as labs 1 and 2 |
| SGLang | [sglang.yaml](sglang.yaml) | v1.0.1, same digest as labs 2 and 2b |
| Load client for SGLang | [aiperf-job.yaml](aiperf-job.yaml), on the system node | AIPerf 0.15.0, same as labs 2 and 2b |
| Model | `Qwen/Qwen2.5-7B-Instruct` BF16, commit `a09a3545`, 15.24 GB | same model as lab 2 |

Why AL2023 and not Bottlerocket: AL2023 gives an SSM shell with `nvidia-smi` on the node, and the AWS guide for self-managed Karpenter uses it. Both support SOCI parallel pull and the NVMe RAID0 disk. The one real cost is that AL2023 needs the device plugin installed; Bottlerocket has it built in.

## Files

| File | What |
| ---- | ---- |
| [install.sh](install.sh) | Installs Karpenter, the device plugin, dcgm-exporter, the NodeClass and NodePool, the `lab03` namespace and both vLLM deployments at 0 replicas |
| [ec2nodeclass.yaml](ec2nodeclass.yaml) | GPU node settings: AL2023, public IP, NVMe RAID0, IMDSv2 with hop limit 1, SOCI parallel pull |
| [nodepool-gpu.yaml](nodepool-gpu.yaml) | g6.xlarge only, at most 1 GPU, node removed 1 minute after it is empty, node replaced after 4 hours at the latest |
| [model-to-s3-job.yaml](model-to-s3-job.yaml) | Copies the model from Hugging Face to the lab bucket, one file at a time, on the system node |
| [vllm-hf.yaml](vllm-hf.yaml) | vLLM that downloads the model from Hugging Face |
| [vllm-s3.yaml](vllm-s3.yaml) | vLLM that streams the model from S3 (`--load-format runai_streamer`, 16 streams) |
| [coldstart.sh](coldstart.sh) | Scales one deployment from 0 to 1, waits for Ready, prints the time per step, scales back to 0 |
| [bench.sh](bench.sh) | 160 requests at concurrency 16, 1,024 tokens in and 128 out, run inside the pod |
| [sglang.yaml](sglang.yaml) | SGLang with the lab 2 settings (`--mem-fraction-static 0.82`, context 8,192); `--enable-mixed-chunk` is switched by the script |
| [aiperf-job.yaml](aiperf-job.yaml) | The lab 2b loads: c = 16, 64, 128 with 96, 256, 512 requests |
| [sglang-mixed.sh](sglang-mixed.sh) | Run 5: SGLang with the flag off, then on, same node and client, then scales to 0 |

## Access and security

| Item | Setting |
| ---- | ------- |
| EKS API | Public endpoint, open to your IP (`/32`) only |
| Nodes | Public subnets, public IP, no NAT gateway. No inbound rule from the internet; node access only through SSM |
| Pod access to AWS | EKS Pod Identity. `vllm` can only read the lab bucket; `model-loader` can also write to it. Nothing else |
| Instance credentials | IMDSv2 only, hop limit 1, so pods can't use the node role |
| Model bucket | Private, all public access blocked, removed by `terraform destroy` with its contents |
| Secrets | None. The model is ungated, so no Hugging Face token |
| vLLM port | ClusterIP service only, nothing exposed outside the cluster |

## Run order

Every step that creates or deletes AWS resources is marked. Run them from `infra/eks-gpu` unless the step says otherwise.

| Step | Command | Time |
| ---- | ------- | ---- |
| 1. Plan | `terraform init && terraform plan -var my_ip_cidr=$(curl -s https://checkip.amazonaws.com)/32 -out=lab.tfplan` | 1 min |
| 2. **Apply** (billing starts) | `terraform apply lab.tfplan` | about 15 min |
| 3. Connect | `$(terraform output -raw kubeconfig)`, then `eval "$(terraform output -raw install_env)"` | |
| 4. Install | `../../labs/lab-03-eks-karpenter/install.sh` | 3 min |
| 5. Model to S3 | `envsubst '${MODELS_BUCKET}' < model-to-s3-job.yaml \| kubectl --context $CLUSTER_NAME apply -f -`, then `kubectl --context $CLUSTER_NAME -n lab03 logs -f job/model-to-s3` until `done` | 5 to 10 min |
| 6. Run 1: cold start, Hugging Face | `./coldstart.sh hf` | 5 to 10 min |
| 7. Run 2: scale to 0 | wait until `kubectl --context $CLUSTER_NAME get nodes -l karpenter.sh/nodepool=gpu` is empty (coldstart.sh already scaled to 0) | 2 min |
| 8. Run 3: cold start, S3 streamer | `./coldstart.sh s3` | 5 to 10 min |
| 9. Run 4: load check | `kubectl --context $CLUSTER_NAME -n lab03 scale deploy/vllm-s3 --replicas=1`, wait for Ready, `./bench.sh s3`, then scale back to 0 | 10 min |
| 10. Run 5: SGLang mixed-chunk | `./sglang-mixed.sh` (scales vLLM to 0 first) | 30 to 40 min |
| 11. Fetch results | already local: `results/` in this folder | |
| 12. **Pre-destroy cleanup** | `ACCOUNT_ID=<your-account-id> ../verify-clean.sh --pre-destroy $CLUSTER_NAME` | 3 min |
| 13. **Destroy** | `terraform destroy -var my_ip_cidr=...` (same IP as in step 1) | about 10 min |
| 14. Verify | `../verify-clean.sh` (exit 0 = clean) | 1 min |

Steps 5 to 10 run from `labs/lab-03-eks-karpenter`. Never skip step 12: Karpenter nodes and instance profiles are not in Terraform state.

To see GPU metrics while a GPU node runs: `kubectl --context $CLUSTER_NAME -n gpu-monitoring port-forward ds/dcgm-exporter 9400`, then `curl -s localhost:9400/metrics | grep DCGM_FI_DEV_GPU_UTIL`.

## Cost

| Item | Rate | For about 3 h |
| ---- | ---- | ------------- |
| EKS control plane | 0.10 USD/h | 0.30 USD |
| t3.medium system node | 0.0416 USD/h | 0.13 USD |
| g6.xlarge, only while a vLLM or SGLang pod runs (about 1.5 h in total) | spot about 0.64 to 0.73, on-demand 0.8048 USD/h | 1.00 to 1.20 USD |
| Public IPv4 addresses (system node, GPU node) | 0.005 USD/h each | 0.03 USD |
| S3 (15 GB for a few hours), EBS root volumes | small | under 0.10 USD |
| **Total** | | **about 1.60 to 1.80 USD**, about 2.50 to 3 USD if the session runs long |

No NAT gateway (it would add 0.045 USD/h plus data charges), no control plane logs, no customer KMS key.

## What to expect, on paper

| Step | Expected | Why |
| ---- | -------- | --- |
| Instance launch to node Ready | 60 to 90 s | EC2 boot plus kubelet join |
| Node Ready to GPU advertised | 20 to 40 s | Device plugin pod has to start on the new node |
| Image pull | 1 to 3 min | vLLM image is several GB; SOCI parallel pull should cut this |
| Model load, Hugging Face | 1 to 2 min | 15 GB download, then load to GPU |
| Model load, S3 streamer | under 1 min | Parallel reads from S3 straight to GPU memory |
| torch.compile and CUDA graphs | 30 to 90 s | Same as on EC2; not cached between cold starts here |

Run 5 on paper: with the flag on, SGLang should keep more requests running at c=64 and c=128, so TTFT drops and ITL rises a little, as vLLM showed in lab 2b. The client talks to SGLang through the cluster network instead of localhost, so compare the two SGLang runs with each other first, and with lab 2b only loosely.

Things to check during the run, not known in advance:

- Whether the Run:ai streamer picks up the Pod Identity credentials. If run 3 fails with an S3 access error, the vLLM log shows it, and the fix goes into the results.
- Whether the AMI's SOCI setting shows in the pull event ("Successfully pulled image ... in Xs").

## Later labs

The `lab03` namespace pattern, the Pod Identity roles and the GPU NodePool are what the Ray and llm-d labs (weeks 7 and 8) build on: KubeRay worker pods use the same toleration and node selector.
