# AWS 3-tier architecture: ALB, private EC2, and RDS

Terraform stack for a small learning architecture on AWS. Public traffic enters an Application Load Balancer, the Express API runs on private EC2 instances, and PostgreSQL runs on a private Multi-AZ RDS instance. Operators reach the private API instances with AWS Systems Manager Session Manager, including from the AWS Toolkit. Each private API instance reaches the internet through the NAT gateway in the same Availability Zone.

![Architecture diagram](docs/architecture.jpg)

## Traffic flow

1. Clients send HTTP to the ALB on port `80`.
2. The ALB forwards to the Express API on port `3000`. The target group health check is `GET /health`.
3. The API queries RDS PostgreSQL on port `5432`.
4. Operators open an SSM session to a private API instance from the AWS Toolkit, the AWS console, or the AWS CLI.
5. The private API downloads Node.js and OS packages through the NAT gateway in the same Availability Zone. The SSM agent uses that same outbound path to register with Systems Manager. App access to the S3 bucket uses the S3 gateway endpoint on both private compute route tables.

## Network layout

| Tier | Subnet | CIDR | AZ | Resources |
| --- | --- | --- | --- | --- |
| Public | `public-a` | `10.0.1.0/24` | `a` | ALB, NAT gateway |
| Public | `public-b` | `10.0.2.0/24` | `b` | ALB, NAT gateway |
| Compute | `private-compute-a` | `10.0.3.0/24` | `a` | Express API EC2 |
| Compute | `private-compute-b` | `10.0.4.0/24` | `b` | Express API EC2 |
| Data | `private-data-a` | `10.0.5.0/24` | `a` | RDS PostgreSQL primary or standby |
| Data | `private-data-b` | `10.0.6.0/24` | `b` | RDS PostgreSQL primary or standby |

The VPC CIDR is `10.0.0.0/16`. Public subnets share one route table and send `0.0.0.0/0` to the internet gateway. Each private compute subnet has its own route table and sends `0.0.0.0/0` to the NAT gateway in the same AZ. Both data subnets share one route table with no internet default route. RDS stays unreachable from the internet (`publicly_accessible = false`, Multi-AZ). AWS assigns private IPs.

## Security groups

| Group | Inbound | Source |
| --- | --- | --- |
| ALB | TCP `80` | `0.0.0.0/0` |
| Express API | TCP `3000` | ALB security group |
| RDS | TCP `5432` | Express API security group |

The API instances have no inbound SSH rule. Session Manager connects through the SSM agent over outbound HTTPS.

## What Terraform creates

- VPC, subnets, per-AZ compute route tables, internet gateway, and a NAT gateway with an Elastic IP in each public subnet
- Internet-facing Application Load Balancer, HTTP listener, and target group
- Ubuntu 24.04 Express API instances (`t3.micro`) with an instance profile for S3 and SSM
- SSH key pair imported from `~/.ssh/id_ed25519.pub` for Session Manager SSH and `deploy.sh`
- RDS PostgreSQL 16 (`db.t3.micro`, 20 GB, encrypted storage, Multi-AZ)
- Private S3 bucket reached from the app subnets through a gateway VPC endpoint

Terraform outputs:

- `alb_dns_name`
- `app_instance_id`
- `app2_instance_id`
- `app_private_ip`
- `app2_private_ip`
- `rds_endpoint`
- `s3_bucket_name`
- `s3_vpc_endpoint_id`

## Prerequisites

- Terraform with the AWS provider `~> 6.0`
- AWS credentials in the shared `default` profile (`~/.aws/credentials`), for example from AWS Toolkit or the AWS CLI
- AWS Toolkit for interactive SSM terminals to the private instances
- AWS CLI and the Session Manager plugin for `deploy.sh`
- An SSH key pair at `~/.ssh/id_ed25519` and `~/.ssh/id_ed25519.pub`
- Bash, OpenSSH, `curl`, and `scp` for `deploy.sh`

## Configure

Copy the example variables file and fill in local values:

```bash
cp terraform.tfvars.example terraform.tfvars
```

`terraform.tfvars` is gitignored. Keep the database password out of git. Terraform authenticates with the shared AWS `default` profile, not with keys in this file.

| Variable | Purpose |
| --- | --- |
| `aws_region` | Region for the provider and resources |
| `db_password` | RDS master password for user `appuser` |

## Deploy infrastructure

```bash
terraform init
terraform plan
terraform apply
```

After apply, wait until each instance shows as a managed node in Systems Manager. Ubuntu 24.04 includes the SSM agent, and the instance profile attaches `AmazonSSMManagedInstanceCore`.

## Deploy the API

After `terraform apply`, run the deploy script from this directory:

```bash
./deploy.sh
```

The script:

1. Reads Terraform outputs and `db_password` from `terraform.tfvars`
2. Waits until both API instances are online in SSM
3. Opens SSH over Session Manager and copies `app/package.json`, `app/package-lock.json`, and `app/server.js`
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

## Session Manager

In Cursor or VS Code with AWS Toolkit:

1. Open the AWS explorer and select the region.
2. Right-click `express-api` or `express-api-2`.
3. Choose **Open terminal to EC2 instance...** for a shell, or **Connect VS Code to EC2 instance** for a remote window.

CLI session:

```bash
aws ssm start-session --target "$(terraform output -raw app_instance_id)"
```

SSH over Session Manager, which `deploy.sh` also uses:

```bash
aws ssm start-session \
  --target "$(terraform output -raw app_instance_id)" \
  --document-name AWS-StartSSHSession \
  --parameters portNumber=22
```

App logs on each private instance are in `/home/ubuntu/app/server.log`.

## Tear down

```bash
terraform destroy
```

RDS is created with `skip_final_snapshot = true`, so destroy does not keep a final snapshot.

## Repository layout

```text
.
├── provider.tf              # AWS provider
├── network.tf               # VPC, subnets, routing, NAT, S3 gateway endpoint
├── security.tf              # ALB, EC2, and RDS security groups
├── alb.tf                   # Application Load Balancer
├── iam.tf                   # App instance role and profile
├── compute.tf               # Key pair and Express API instances
├── storage.tf               # S3 bucket
├── database.tf              # RDS PostgreSQL
├── outputs.tf
├── variables.tf
├── terraform.tf
├── terraform.tfvars.example
├── deploy.sh                # Copy and start the API over SSM
├── docs/architecture.jpg
└── app/
    ├── server.js
    ├── package.json
    └── .env.example
```
