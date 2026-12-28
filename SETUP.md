# One-time setup

Run these once before lab 01. `RO` = read-only, `CHG` = changes something.

## 1. GPU quotas

New accounts start with GPU vCPU quotas at 0, so no g6 instance can launch until you raise them.

```bash
# RO: current values (both start at 0)
aws service-quotas list-service-quotas --service-code ec2 --region $REGION \
  --query "Quotas[?contains(QuotaName,'G and VT')].[QuotaName,QuotaCode,Value]" --output table

# CHG: request 8 vCPU each (on-demand, spot)
aws service-quotas request-service-quota-increase --service-code ec2 --region $REGION \
  --quota-code L-DB2E81BA --desired-value 8
aws service-quotas request-service-quota-increase --service-code ec2 --region $REGION \
  --quota-code L-3819A6DF --desired-value 8

# RO: request status (repeat until APPROVED)
aws service-quotas list-requested-service-quota-change-history --service-code ec2 --region $REGION \
  --query "RequestedQuotas[?contains(QuotaName,'G and VT')].[QuotaName,DesiredValue,Status,CaseId]" --output table
```

## 2. Session Manager plugin (CHG, local machine, Ubuntu/WSL)

The plugin lets `aws ssm start-session` open a shell and forward ports with no SSH key and no open inbound port.

```bash
curl -fsSL "https://s3.amazonaws.com/session-manager-downloads/plugin/latest/ubuntu_64bit/session-manager-plugin.deb" \
  -o /tmp/session-manager-plugin.deb
sudo dpkg -i /tmp/session-manager-plugin.deb
session-manager-plugin --version      # RO: verify
```

## 3. Terraform (RO, local check)

`terraform apply` creates each lab's AWS resources (IAM role, security group, instance) and `terraform destroy` removes them, so nothing is made by hand and nothing is left between sessions. Details: [infra/README.md](infra/README.md).

```bash
terraform version                                  # expect >= 1.10
cd infra/ec2-gpu-box && terraform init           # once; downloads the AWS provider
terraform plan                                     # RO: expect 6 to add
```

