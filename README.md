# AWS 3-tier architecture: ALB, private EC2, and RDS

Terraform stack for a small learning architecture on AWS. Public traffic enters an Application Load Balancer, the Express API runs on a private EC2 instance, and PostgreSQL runs on a private RDS instance. A bastion host is the only SSH entry point, and the private API reaches the internet through a NAT gateway.

![Architecture diagram](docs/architecture.jpg)

## Traffic flow

1. Clients send HTTP to the ALB on port `80`.
2. The ALB forwards to the Express API on port `3000`. The target group health check is `GET /health`.
3. The API queries RDS PostgreSQL on port `5432`.
4. Operators SSH to the bastion from `my_ip`, then jump to the private API instance.
5. The private API downloads Node.js and OS packages through the NAT gateway in public subnet A.

## Network layout

| Tier | Subnet | CIDR | AZ | Resources |
| --- | --- | --- | --- | --- |
| Public | `public-a` | `10.0.1.0/24` | `a` | ALB, bastion, NAT gateway |
| Public | `public-b` | `10.0.2.0/24` | `b` | ALB (second public subnet required) |
| Compute | `private-compute-a` | `10.0.3.0/24` | `a` | Express API EC2 |
| Data | `private-data-a` | `10.0.5.0/24` | `a` | RDS PostgreSQL |
| Data | `private-data-b` | `10.0.6.0/24` | `b` | RDS subnet group only |

The VPC CIDR is `10.0.0.0/16`. Public subnets route `0.0.0.0/0` to the internet gateway. The private compute subnet routes `0.0.0.0/0` to the NAT gateway. RDS stays unreachable from the internet (`publicly_accessible = false`, Single-AZ).

## Security groups

| Group | Inbound | Source |
| --- | --- | --- |
| ALB | TCP `80` | `0.0.0.0/0` |
| Bastion | TCP `22` | `my_ip` |
| Express API | TCP `3000` | ALB security group |
| Express API | TCP `22` | Bastion security group |
| RDS | TCP `5432` | Express API security group |

## What Terraform creates

- VPC, subnets, route tables, internet gateway, and NAT gateway with an Elastic IP
- Internet-facing Application Load Balancer, HTTP listener, and target group
- Ubuntu 24.04 bastion and Express API instances (`t3.micro`)
- SSH key pair imported from `~/.ssh/id_ed25519.pub`
- RDS PostgreSQL 16 (`db.t3.micro`, 20 GB, encrypted storage)

Terraform outputs:

- `alb_dns_name`
- `bastion_public_ip`
- `app_private_ip`
- `rds_endpoint`

## Prerequisites

- Terraform with the AWS provider `~> 6.0`
- AWS credentials with permission to create the resources above
- An SSH key pair at `~/.ssh/id_ed25519` and `~/.ssh/id_ed25519.pub`
- Bash, OpenSSH, `curl`, and `scp` for `deploy.sh`
- Your public IP in CIDR form, for example `203.0.113.10/32`

## Configure

Copy the example variables file and fill in local values:

```bash
cp terraform.tfvars.example terraform.tfvars
```

`terraform.tfvars` is gitignored. Keep access keys and the database password out of git.

| Variable | Purpose |
| --- | --- |
| `aws_region` | Region for the provider and resources |
| `aws_access_key` | AWS access key used by Terraform |
| `aws_secret_key` | AWS secret key used by Terraform |
| `my_ip` | CIDR allowed to SSH to the bastion |
| `db_password` | RDS master password for user `appuser` |

## Deploy infrastructure

```bash
terraform init
terraform plan
terraform apply
```

## Deploy the API

After `terraform apply`, run the deploy script from this directory:

```bash
./deploy.sh
```

The script:

1. Reads Terraform outputs and `db_password` from `terraform.tfvars`
2. SSHs to the bastion, then jumps to the private API instance
3. Copies `app/package.json`, `app/package-lock.json`, and `app/server.js`
4. Confirms outbound internet through NAT, installs Node.js LTS if needed, and runs `npm ci --omit=dev`
5. Writes a remote `.env` with the RDS endpoint and starts `node server.js` on port `3000`
6. Waits until `http://<alb-dns>/health` succeeds

## API

| Method | Path | Purpose |
| --- | --- | --- |
| `GET` | `/` | Service index |
| `GET` | `/health` | Process health used by the ALB |
| `GET` | `/health/db` | Creates the `notes` table if needed, seeds three rows, and returns them |

Example checks:

```bash
curl "http://$(terraform output -raw alb_dns_name)/health"
curl "http://$(terraform output -raw alb_dns_name)/health/db"
```

## SSH

```bash
ssh -i ~/.ssh/id_ed25519 ubuntu@$(terraform output -raw bastion_public_ip)
ssh -i ~/.ssh/id_ed25519 -J ubuntu@$(terraform output -raw bastion_public_ip) ubuntu@$(terraform output -raw app_private_ip)
```

App logs on the private instance are in `/home/ubuntu/app/server.log`.

## Tear down

```bash
terraform destroy
```

RDS is created with `skip_final_snapshot = true`, so destroy does not keep a final snapshot.

## Repository layout

```text
.
├── main.tf                  # VPC, ALB, EC2, RDS, security groups
├── variables.tf
├── terraform.tf
├── terraform.tfvars.example
├── deploy.sh                # Copy and start the API through the bastion
├── docs/architecture.jpg
└── app/
    ├── server.js
    ├── package.json
    └── .env.example
```
