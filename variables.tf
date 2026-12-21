variable "aws_region" {
  type        = string
  description = "AWS region for the provider and EC2 instances"
}

variable "aws_access_key" {
  type        = string
  description = "AWS access key for Terraform to authenticate with the provider"
  sensitive   = true
}

variable "aws_secret_key" {
  type        = string
  description = "AWS secret key for Terraform to authenticate with the provider"
  sensitive   = true
}

variable "my_ip" {
  type        = string
  description = "My IP address for SSH access to the EC2 instance"
}

variable "db_password" {
  type        = string
  description = "Password for the database"
  sensitive   = true
}