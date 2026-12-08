output "aws_region" {
  description = "Região onde os recursos foram criados."
  value       = var.aws_region
}

output "vpc_id" {
  description = "VPC para o servidor da aplicação."
  value       = aws_vpc.main.id
}

output "subnet_id" {
  description = "Sub-rede pública para a EC2; definir IP público na criação da instância."
  value       = aws_subnet.web.id
}

output "public_subnet_ids" {
  description = "Sub-redes públicas, em zonas diferentes, para o futuro ALB."
  value       = [aws_subnet.web.id, aws_subnet.web_secondary.id]
}

output "security_group_id" {
  description = "Grupo de segurança a associar à EC2."
  value       = aws_security_group.web.id
}

output "internet_gateway_id" {
  description = "Gateway de Internet da VPC."
  value       = aws_internet_gateway.main.id
}

output "route_table_id" {
  description = "Tabela associada à sub-rede web."
  value       = aws_route_table.web.id
}

output "alb_dns_name" {
  description = "DNS do ALB para configurar o domínio público; não substitui o domínio do certificado."
  value       = try(aws_lb.web[0].dns_name, null)
}

output "alb_zone_id" {
  description = "Hosted zone ID do ALB para um registro Alias no Route 53."
  value       = try(aws_lb.web[0].zone_id, null)
}

output "alb_security_group_id" {
  description = "Security Group do ALB."
  value       = try(aws_security_group.alb[0].id, null)
}

output "alb_target_group_arn" {
  description = "Grupo de destinos para futura associação ao Auto Scaling."
  value       = try(aws_lb_target_group.web[0].arn, null)
}

output "alb_alarm_names" {
  description = "Alarmes do ALB e da aplicação; null enquanto o ALB estiver desativado."
  value       = var.enable_alb ? { for key, alarm in aws_cloudwatch_metric_alarm.alb : key => alarm.alarm_name } : null
}

output "alarm_notification_topic_arn" {
  description = "Tópico SNS dos alarmes; o recebimento exige confirmar a assinatura por e-mail."
  value       = try(aws_sns_topic.alarm_notifications[0].arn, null)
}


output "application_ami_id" {
  description = "AMI capturada pelo Terraform; null se create_application_ami estiver desativado."
  value       = try(aws_ami_from_instance.application[0].id, null)
}

output "autoscaling_group_name" {
  description = "Nome do ASG; null enquanto desativado."
  value       = try(aws_autoscaling_group.application[0].name, null)
}

output "autoscaling_launch_template_id" {
  description = "Launch Template das novas instâncias; null enquanto desativado."
  value       = try(aws_launch_template.application[0].id, null)
}

output "autoscaling_security_group_id" {
  description = "Security Group exclusivo das EC2 do ASG; null enquanto desativado."
  value       = try(aws_security_group.autoscaling[0].id, null)
}

output "waf_web_acl_arn" {
  description = "Web ACL regional associada ao ALB; null enquanto desativada."
  value       = try(aws_wafv2_web_acl.web[0].arn, null)
}
