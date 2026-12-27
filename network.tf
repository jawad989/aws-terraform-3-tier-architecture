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