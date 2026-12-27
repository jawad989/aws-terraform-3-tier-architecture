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