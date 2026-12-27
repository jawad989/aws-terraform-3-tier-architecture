variable "aws_region" {
  type        = string
  description = "AWS region for the provider and EC2 instances"
}

variable "db_password" {
  type        = string
  description = "Password for the database"
  sensitive   = true
}