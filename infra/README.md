# Infrastructure

Each lab group gets its own Terraform stack with everything it needs (IAM role, security group, compute), so a single `terraform destroy` removes all of it.

| Stack | Labs | What |
| ----- | ---- | ---- |
| [ec2-gpu-box](ec2-gpu-box/) | 01, 02 | One spot GPU instance (g6.xlarge), SSM access only, no inbound ports, auto-shutdown |
| eks-gpu (coming later) | 03-07 | EKS + Karpenter GPU NodePools, based on the official EKS AI/ML Terraform guide |
| [verify-clean.sh](verify-clean.sh) | all | Pre-destroy Kubernetes cleanup for the EKS labs, plus a read-only check for AWS leftovers |

Use a sandbox AWS account in `us-east-1`. The stacks use the `default` profile unless you set `AWS_PROFILE` and `-var aws_profile=...`. Terraform state stays local and is git-ignored.

`verify-clean.sh --pre-destroy` needs `ACCOUNT_ID` set to your 12-digit sandbox account ID (`export ACCOUNT_ID=<your-account-id>`). The read-only check works without it.

All resources carry the tags `project=gpu-kitchen-labs`, `lab=<lab id>` and `managed-by=terraform`.

## Session flow: ec2-gpu-box (labs 01, 02)

| Step | Command | Why |
| ---- | ------- | --- |
| 1. Init (first time) | `cd ec2-gpu-box && terraform init` | Download the AWS provider |
| 2. Plan | `terraform plan -out=lab.tfplan` | See exactly what will be created before billing starts |
| 3. Apply | `terraform apply lab.tfplan` | Create the role, security group and spot instance (billing starts) |
| 4. Connect | `$(terraform output -raw connect)` | Shell through SSM, no SSH key, no open port |
| 5. Lab work | see [../labs/lab-01-ec2-vllm.md](../labs/lab-01-ec2-vllm.md) | |
| 6. Destroy | `terraform destroy` | Remove everything; billing stops |
| 7. Verify | `../verify-clean.sh` | Confirm nothing billable is left (exit 0 = clean) |

Options: `-var use_spot=false` (on-demand if spot capacity is short), `-var availability_zone=us-east-1a`, `-var lab=lab-02`, `-var auto_shutdown_minutes=180`.

## Session flow: eks-gpu (planned, labs 03-07)

The `eks-gpu/` stack is not in this repository yet. The table is the planned flow; the `--pre-destroy` mode of `verify-clean.sh` it relies on already exists.

| Step | Command | Why |
| ---- | ------- | --- |
| 1. Apply | `terraform apply` in `eks-gpu/` | Cluster and Karpenter (about 15 min) |
| 2. Lab work | Helm / kubectl / Argo CD on the cluster | |
| 3. **Pre-destroy cleanup** | `../verify-clean.sh --pre-destroy <kube-context>` | Delete lab namespaces, ingresses, LoadBalancer services, PVCs and Karpenter NodePools, then wait until Karpenter has removed its nodes. Refuses any context that is not an `upskill*` EKS cluster in `$ACCOUNT_ID` |
| 4. Destroy | `terraform destroy` | Remove cluster, VPC, IAM |
| 5. Verify | `../verify-clean.sh` | Confirm nothing billable is left |

Never skip step 3. Karpenter nodes, load balancers and EBS volumes created from inside Kubernetes are not in Terraform state, so without the cleanup they stay, keep billing and block the VPC delete.

## Cost guards

| Guard | Effect |
| ----- | ------ |
| Spot, one-time | About 0.64 to 0.73 USD/h instead of 0.8048 USD/h on-demand in us-east-1 |
| Auto-shutdown after 240 min; on-demand sets shutdown behavior `terminate`, and a one-time spot instance always terminates | A forgotten instance stops by itself; worst case about 3 USD |
| AWS Budget (set one up) | Email at 80% of a small monthly limit, e.g. 10 USD |
| `verify-clean.sh` after every destroy | Catches leftovers |

After an auto-shutdown or a spot interruption the instance is gone, but Terraform state still lists it. Run `terraform destroy` anyway to remove the role and security group.

The SSM agent on the DLAMI registers on its own; the instance shows up in `aws ssm describe-instance-information`. AWS rejects a shutdown behavior on spot instances ("Modifying 'instanceInitiatedShutdownBehavior' is not supported for spot instances"), so the stack sets it only on-demand. A one-time spot instance can't be stopped, so the auto-shutdown terminates it.
