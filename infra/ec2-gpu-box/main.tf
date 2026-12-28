# GPU box for labs 01 and 02: one spot GPU instance, reachable only through SSM.
# Everything here is removed by `terraform destroy`.

data "aws_ssm_parameter" "dlami" {
  name = var.ami_ssm_parameter
}

data "aws_vpc" "default" {
  default = true
}

data "aws_subnet" "lab" {
  vpc_id            = data.aws_vpc.default.id
  availability_zone = var.availability_zone
  default_for_az    = true
}

# IAM: the instance may only register with SSM.
data "aws_iam_policy_document" "ec2_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "ssm" {
  name               = "upskill-${var.lab}-ssm"
  assume_role_policy = data.aws_iam_policy_document.ec2_assume.json
}

resource "aws_iam_role_policy_attachment" "ssm_core" {
  role       = aws_iam_role.ssm.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "ssm" {
  name = "upskill-${var.lab}-ssm"
  role = aws_iam_role.ssm.name
}

# Network: no inbound rules. Outbound only, for SSM, image and model downloads.
resource "aws_security_group" "box" {
  name        = "upskill-${var.lab}-no-inbound"
  description = "upskill ${var.lab}: no inbound, outbound only"
  vpc_id      = data.aws_vpc.default.id
}

resource "aws_vpc_security_group_egress_rule" "all_out" {
  security_group_id = aws_security_group.box.id
  description       = "Outbound for SSM, container registry, Hugging Face"
  ip_protocol       = "-1"
  cidr_ipv4         = "0.0.0.0/0"
}

resource "aws_instance" "gpu" {
  ami                                  = data.aws_ssm_parameter.dlami.insecure_value
  instance_type                        = var.instance_type
  subnet_id                            = data.aws_subnet.lab.id
  vpc_security_group_ids               = [aws_security_group.box.id]
  iam_instance_profile                 = aws_iam_instance_profile.ssm.name
  instance_initiated_shutdown_behavior = var.use_spot ? null : "terminate"

  user_data = templatefile("${path.module}/user_data.sh.tftpl", {
    auto_shutdown_minutes = var.auto_shutdown_minutes
  })
  user_data_replace_on_change = true

  dynamic "instance_market_options" {
    for_each = var.use_spot ? [1] : []
    content {
      market_type = "spot"
      spot_options {
        spot_instance_type             = "one-time"
        instance_interruption_behavior = "terminate"
      }
    }
  }

  metadata_options {
    http_tokens   = "required"
    http_endpoint = "enabled"
  }

  root_block_device {
    volume_size           = var.root_volume_gb
    volume_type           = "gp3"
    encrypted             = true
    delete_on_termination = true
  }

  tags = {
    Name = "upskill-${var.lab}-gpu"
  }

  depends_on = [aws_iam_role_policy_attachment.ssm_core]
}
