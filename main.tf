provider "aws" {
  region = var.aws_region
}

# VPC
resource "aws_vpc" "main" {
  cidr_block           = "10.0.0.0/16"
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = {
    Name = "learning-vpc"
  }
}

# Subnets
resource "aws_subnet" "public_a" {
  vpc_id            = aws_vpc.main.id
  cidr_block        = "10.0.1.0/24"
  availability_zone = "${var.aws_region}a"

  tags = {
    Name = "public-a subnet"
  }
}

# alb has to have a public subnet in each availability zone
resource "aws_subnet" "public_b" {
  vpc_id            = aws_vpc.main.id
  cidr_block        = "10.0.2.0/24"
  availability_zone = "${var.aws_region}b"

  tags = {
    Name = "public-b subnet"
  }
}

resource "aws_subnet" "private_compute_a" {
  vpc_id            = aws_vpc.main.id
  cidr_block        = "10.0.3.0/24"
  availability_zone = "${var.aws_region}a"

  tags = {
    Name = "private-compute-a subnet"
  }
}


resource "aws_subnet" "private_compute_b" {
  vpc_id            = aws_vpc.main.id
  cidr_block        = "10.0.4.0/24"
  availability_zone = "${var.aws_region}b"

  tags = {
    Name = "private-compute-b subnet"
  }
}

resource "aws_subnet" "private_data_a" {
  vpc_id            = aws_vpc.main.id
  cidr_block        = "10.0.5.0/24"
  availability_zone = "${var.aws_region}a"

  tags = {
    Name = "private-data-a subnet"
  }
}

# Required by RDS aws_db_subnet_group (2+ AZs), even for Single-AZ DB
resource "aws_subnet" "private_data_b" {
  vpc_id            = aws_vpc.main.id
  cidr_block        = "10.0.6.0/24"
  availability_zone = "${var.aws_region}b"

  tags = {
    Name = "private-data-b subnet"
  }
}

# Route Tables
resource "aws_route_table" "public" {
  vpc_id = aws_vpc.main.id

  tags = {
    Name = "public-rt"
  }
}

resource "aws_route_table" "private_compute" {
  vpc_id = aws_vpc.main.id

  tags = {
    Name = "private-compute-rt"
  }
}

resource "aws_route_table" "private_data" {
  vpc_id = aws_vpc.main.id

  tags = {
    Name = "private-data-rt"
  }
}

# Route Table Associations
resource "aws_route_table_association" "public" {
  for_each = {
    a = aws_subnet.public_a.id
    b = aws_subnet.public_b.id
  }

  subnet_id      = each.value
  route_table_id = aws_route_table.public.id
}

resource "aws_route_table_association" "private_compute" {
  for_each = {
    a = aws_subnet.private_compute_a.id
    b = aws_subnet.private_compute_b.id
  }

  subnet_id      = each.value
  route_table_id = aws_route_table.private_compute.id
}

resource "aws_route_table_association" "private_data" {
  for_each = {
    a = aws_subnet.private_data_a.id
    b = aws_subnet.private_data_b.id
  }

  subnet_id      = each.value
  route_table_id = aws_route_table.private_data.id
}

# Internet Gateway
resource "aws_internet_gateway" "main" {
  vpc_id = aws_vpc.main.id

  tags = {
    Name = "learning-igw"
  }
}

# Public Route(makes the pubic subnet truly public by directing the packets to igw)
resource "aws_route" "public_internet_access" {
  route_table_id         = aws_route_table.public.id
  destination_cidr_block = "0.0.0.0/0"
  gateway_id             = aws_internet_gateway.main.id
  depends_on             = [aws_internet_gateway.main]
}

# Private compute reaches the internet through the NAT gateway
resource "aws_route" "private_compute_internet_access" {
  route_table_id         = aws_route_table.private_compute.id
  destination_cidr_block = "0.0.0.0/0"
  nat_gateway_id         = aws_nat_gateway.main.id
  depends_on             = [aws_nat_gateway.main]
}

# NAT Gateway Elastic IP
resource "aws_eip" "nat" {
  domain     = "vpc"
  depends_on = [aws_internet_gateway.main]

  tags = {
    Name = "nat-eip"
  }
}

# NAT Gateway
resource "aws_nat_gateway" "main" {
  allocation_id = aws_eip.nat.id
  subnet_id     = aws_subnet.public_a.id
  depends_on    = [aws_internet_gateway.main]

  tags = {
    Name = "nat-gateway"
  }
}

data "aws_caller_identity" "current" {}

# App object storage. Bucket names are global, so the account ID keeps this unique.
resource "aws_s3_bucket" "app" {
  bucket        = "learning-app-uploads-${data.aws_caller_identity.current.account_id}"
  force_destroy = true

  tags = {
    Name = "learning-app-uploads"
  }
}

resource "aws_s3_bucket_public_access_block" "app" {
  bucket = aws_s3_bucket.app.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_server_side_encryption_configuration" "app" {
  bucket = aws_s3_bucket.app.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

# Gateway endpoints inject an S3 prefix-list route into the attached route tables.
# The app instance is in private compute, so this is the table that currently sends S3 traffic to NAT.
resource "aws_vpc_endpoint" "s3" {
  vpc_id            = aws_vpc.main.id
  service_name      = "com.amazonaws.${var.aws_region}.s3"
  vpc_endpoint_type = "Gateway"
  route_table_ids   = [aws_route_table.private_compute.id]

  tags = {
    Name = "s3-gateway-endpoint"
  }
}

resource "aws_s3_bucket_policy" "app" {
  bucket = aws_s3_bucket.app.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "DenyInsecureTransport"
        Effect    = "Deny"
        Principal = "*"
        Action    = "s3:*"
        Resource = [
          aws_s3_bucket.app.arn,
          "${aws_s3_bucket.app.arn}/*",
        ]
        Condition = {
          Bool = {
            "aws:SecureTransport" = "false"
          }
        }
      },
      {
        Sid       = "AllowOnlyFromS3GatewayEndpoint"
        Effect    = "Deny"
        Principal = "*"
        Action    = "s3:*"
        Resource = [
          aws_s3_bucket.app.arn,
          "${aws_s3_bucket.app.arn}/*",
        ]
        Condition = {
          StringNotEquals = {
            "aws:SourceVpce" = aws_vpc_endpoint.s3.id
          }
        }
      },
    ]
  })

  depends_on = [aws_s3_bucket_public_access_block.app]
}

# ALB
# Define ALB
resource "aws_lb" "main" {
  name               = "alb"
  internal           = false
  load_balancer_type = "application"
  security_groups    = [aws_security_group.alb.id]
  subnets            = [aws_subnet.public_a.id, aws_subnet.public_b.id]

  tags = {
    Name = "alb"
  }
}

# ALB Target Group
resource "aws_lb_target_group" "main" {
  name     = "alb-target-group"
  port     = 3000
  protocol = "HTTP"
  vpc_id   = aws_vpc.main.id

  health_check {
    path                = "/health" # make sure Express exposes this, or use "/"
    protocol            = "HTTP"
    matcher             = "200"
    interval            = 30
    healthy_threshold   = 2
    unhealthy_threshold = 2
  }
}

resource "aws_lb_listener" "http" {
  load_balancer_arn = aws_lb.main.arn
  port              = 80
  protocol          = "HTTP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.main.arn
  }
}

resource "aws_lb_target_group_attachment" "app" {
  target_group_arn = aws_lb_target_group.main.arn
  target_id        = aws_instance.app.id
  port             = 3000
}

#attach the 2nd ec2 to the alb
resource "aws_lb_target_group_attachment" "app2" {
  target_group_arn = aws_lb_target_group.main.arn
  target_id        = aws_instance.app2.id
  port             = 3000
}

# Security Groups
resource "aws_security_group" "alb" {
  name        = "alb-sg"
  description = "Allow HTTP from internet to ALB"
  vpc_id      = aws_vpc.main.id

  ingress {
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "alb-sg"
  }
}

resource "aws_security_group" "ec2" {
  name        = "ec2-sg"
  description = "Allow Express port 3000 from ALB"
  vpc_id      = aws_vpc.main.id

  ingress {
    from_port       = 3000
    to_port         = 3000
    protocol        = "tcp"
    security_groups = [aws_security_group.alb.id]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "ec2-sg"
  }
}

resource "aws_security_group" "rds" {
  name        = "rds-postgres-sg"
  description = "Allow PostgreSQL only from EC2 SG"
  vpc_id      = aws_vpc.main.id

  ingress {
    from_port       = 5432
    to_port         = 5432
    protocol        = "tcp"
    security_groups = [aws_security_group.ec2.id]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "rds-postgres-sg"
  }
}

# IAM role for the app instances. The SDK on EC2 reads temporary credentials from instance metadata,
# so access keys do not belong in the app .env file. SSM uses the same role to register the instances.
resource "aws_iam_role" "app" {
  name = "express-app-s3-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Principal = {
          Service = "ec2.amazonaws.com"
        }
        Action = "sts:AssumeRole"
      },
    ]
  })

  tags = {
    Name = "express-app-s3-role"
  }
}

resource "aws_iam_role_policy" "app_s3" {
  name = "express-app-s3"
  role = aws_iam_role.app.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "ListAppBucket"
        Effect = "Allow"
        Action = [
          "s3:ListBucket",
          "s3:GetBucketLocation",
        ]
        Resource = aws_s3_bucket.app.arn
      },
      {
        Sid    = "ReadWriteDeleteAppObjects"
        Effect = "Allow"
        Action = [
          "s3:GetObject",
          "s3:PutObject",
          "s3:DeleteObject",
        ]
        Resource = "${aws_s3_bucket.app.arn}/*"
      },
    ]
  })
}

resource "aws_iam_role_policy_attachment" "app_ssm" {
  role       = aws_iam_role.app.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "app" {
  name = "express-app-profile"
  role = aws_iam_role.app.name
}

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

# resource "aws_eip" "ec2" {
#   domain = "vpc"

#   tags = {
#     Name = "express-ec2-eip"
#   }
# }

# resource "aws_eip_association" "ec2" {
#   instance_id   = aws_instance.app.id
#   allocation_id = aws_eip.ec2.id
# }

# --- RDS PostgreSQL in Private Subnets ---
resource "aws_db_subnet_group" "main" {
  name       = "learning-db-subnet-group"
  subnet_ids = [aws_subnet.private_data_a.id, aws_subnet.private_data_b.id]

  tags = {
    Name = "learning-db-subnet-group"
  }
}

resource "aws_db_instance" "postgres" {
  identifier             = "learning-postgres"
  engine                 = "postgres"
  engine_version         = "16"
  instance_class         = "db.t3.micro"
  allocated_storage      = 20
  storage_encrypted      = true
  db_name                = "appdb"
  username               = "appuser"
  password               = var.db_password
  db_subnet_group_name   = aws_db_subnet_group.main.name
  vpc_security_group_ids = [aws_security_group.rds.id]
  publicly_accessible    = false
  multi_az               = false
  skip_final_snapshot    = true

  tags = {
    Name = "learning-postgres"
  }
}

output "alb_dns_name" {
  value = aws_lb.main.dns_name
}

output "app_instance_id" {
  value = aws_instance.app.id
}

output "app2_instance_id" {
  value = aws_instance.app2.id
}

output "app_private_ip" {
  value = aws_instance.app.private_ip
}

output "app2_private_ip" {
  value = aws_instance.app2.private_ip
}

output "rds_endpoint" {
  value = aws_db_instance.postgres.address
}

output "s3_bucket_name" {
  value = aws_s3_bucket.app.bucket
}

output "s3_vpc_endpoint_id" {
  value = aws_vpc_endpoint.s3.id
}