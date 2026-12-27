# --- App EC2 in private compute, reached with SSM Session Manager ---
resource "aws_key_pair" "learning" {
  key_name   = "learning-key"
  public_key = file(pathexpand("~/.ssh/id_ed25519.pub"))
}

data "aws_ami" "ubuntu" {
  most_recent = true

  filter {
    name   = "name"
    values = ["ubuntu/images/hvm-ssd-gp3/ubuntu-noble-24.04-amd64-server-*"]
  }

  owners = ["099720109477"] # Canonical
}

resource "aws_instance" "app" {
  ami                    = data.aws_ami.ubuntu.id
  instance_type          = "t3.micro"
  subnet_id              = aws_subnet.private_compute_a.id
  vpc_security_group_ids = [aws_security_group.ec2.id]
  key_name               = aws_key_pair.learning.key_name
  iam_instance_profile   = aws_iam_instance_profile.app.name

  lifecycle {
    ignore_changes = [associate_public_ip_address]
  }

  tags = {
    Name = "express-api"
  }
}

# 2nd ec2 definition because aws places ec2 compute physically in the availability zone
resource "aws_instance" "app2" {
  ami                    = data.aws_ami.ubuntu.id
  instance_type          = "t3.micro"
  subnet_id              = aws_subnet.private_compute_b.id
  vpc_security_group_ids = [aws_security_group.ec2.id]
  key_name               = aws_key_pair.learning.key_name
  iam_instance_profile   = aws_iam_instance_profile.app.name

  lifecycle {
    ignore_changes = [associate_public_ip_address]
  }

  tags = {
    Name = "express-api-2"
  }
}