# Infrastructure

Each lab group gets its own Terraform stack with everything it needs (IAM role, security group, compute), so a single `terraform destroy` removes all of it.

| Stack | Labs | What |
| ----- | ---- | ---- |
| [ec2-gpu-box](ec2-gpu-box/) | 01, 02 | One spot GPU instance (g6.xlarge), SSM access only, no inbound ports, auto-shutdown |
| [eks-gpu](eks-gpu/) | 03-07 | EKS 1.37 in public subnets (no NAT), one t3.medium system node, Karpenter for GPU nodes, S3 bucket for model weights, Pod Identity roles |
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
| 5b. Fetch results | `../fetch-scp.sh <results-dir> <local-dir>` | One tar stream over SSH through SSM, with a one-time key that is removed after; no open port, no key pair |
| 6. Destroy | `terraform destroy` | Remove everything; billing stops |
| 7. Verify | `../verify-clean.sh` | Confirm nothing billable is left (exit 0 = clean) |

Options: `-var use_spot=false` (on-demand if spot capacity is short), `-var availability_zone=us-east-1a`, `-var lab=lab-02`, `-var auto_shutdown_minutes=180`.

## Session flow: eks-gpu (labs 03-07)

The full lab 03 run, with the add-on install and the measurements, is in [../labs/lab-03-eks-karpenter/README.md](../labs/lab-03-eks-karpenter/README.md). `my_ip_cidr` is required: only that address can reach the EKS API.

| Step | Command | Why |
| ---- | ------- | --- |
| 1. Plan | `cd eks-gpu && terraform init && terraform plan -var my_ip_cidr=$(curl -s https://checkip.amazonaws.com)/32 -out=lab.tfplan` | See what will be created |
| 2. Apply | `terraform apply lab.tfplan` | Cluster, system node, Karpenter IAM and queue, bucket (about 15 min) |
| 2b. Lab work | `install.sh` of the lab, then kubectl and Helm | |
| 3. **Pre-destroy cleanup** | `../verify-clean.sh --pre-destroy <kube-context>` | Delete lab namespaces, ingresses, LoadBalancer services, PVCs and Karpenter NodePools, wait until Karpenter has removed its nodes, then delete the EC2NodeClasses so Karpenter removes its instance profiles. Refuses any context that is not an `upskill*` EKS cluster in `$ACCOUNT_ID` |
| 4. Destroy | `terraform destroy` | Remove cluster, VPC, IAM |
| 5. Verify | `../verify-clean.sh` | Confirm nothing billable is left |

Never skip step 3. Karpenter nodes, instance profiles, load balancers and EBS volumes created from inside Kubernetes are not in Terraform state, so without the cleanup they stay, keep billing and block the VPC delete.

## Cost guards

| Guard | Effect |
| ----- | ------ |
| Spot, one-time | About 0.64 to 0.73 USD/h instead of 0.8048 USD/h on-demand in us-east-1 |
| Auto-shutdown after 240 min; on-demand sets shutdown behavior `terminate`, and a one-time spot instance always terminates | A forgotten instance stops by itself; worst case about 3 USD |
| AWS Budget (set one up) | Email at 80% of a small monthly limit, e.g. 10 USD |
| `verify-clean.sh` after every destroy | Catches leftovers |

After an auto-shutdown or a spot interruption the instance is gone, but Terraform state still lists it. Run `terraform destroy` anyway to remove the role and security group.

The SSM agent on the DLAMI registers on its own; the instance shows up in `aws ssm describe-instance-information`. AWS rejects a shutdown behavior on spot instances ("Modifying 'instanceInitiatedShutdownBehavior' is not supported for spot instances"), so the stack sets it only on-demand. A one-time spot instance can't be stopped, so the auto-shutdown terminates it.
