# Provedor simulado: nenhum grupo ou EC2 é criado na AWS.
mock_provider "aws" {
  mock_resource "aws_sns_topic" {
    defaults = { arn = "arn:aws:sns:us-east-1:123456789012:tes-testes-alarm-notifications" }
  }
  mock_resource "aws_lb" {
    defaults = {
      arn        = "arn:aws:elasticloadbalancing:us-east-1:123456789012:loadbalancer/app/tes-alb/1234567890123456"
      arn_suffix = "app/tes-alb/1234567890123456"
    }
  }
  mock_resource "aws_lb_target_group" {
    defaults = {
      arn        = "arn:aws:elasticloadbalancing:us-east-1:123456789012:targetgroup/tes-web-tg/1234567890123456"
      arn_suffix = "targetgroup/tes-web-tg/1234567890123456"
    }
  }
  mock_resource "aws_lb_listener" {
    defaults = { arn = "arn:aws:elasticloadbalancing:us-east-1:123456789012:listener/app/tes-alb/1234567890123456/1234567890123456" }
  }
  mock_resource "aws_launch_template" {
    defaults = { id = "lt-0123456789abcdef0", latest_version = 1 }
  }
  mock_resource "aws_ami_from_instance" {
    defaults = { id = "ami-0aaaaaaaaaaaaaaaa" }
  }
  mock_resource "aws_autoscaling_policy" {
    defaults = { arn = "arn:aws:autoscaling:us-east-1:123456789012:scalingPolicy:00000000-0000-0000-0000-000000000000:autoScalingGroupName/tes-app-asg:policyName/tes-add-instance" }
  }
  mock_data "aws_instance" {
    defaults = {
      id = "i-0123456789abcdef0", subnet_id = "subnet-00000000000000001", vpc_security_group_ids = ["sg-0123456789abcdef0"]
    }
  }
  mock_data "aws_ami" {
    defaults = { architecture = "x86_64", root_device_type = "ebs", root_device_name = "/dev/sda1", state = "available" }
  }
  mock_data "aws_subnet" {
    defaults = { vpc_id = "vpc-0123456789abcdef0", availability_zone = "us-east-1a", map_public_ip_on_launch = false }
  }
}

override_resource {
  target = aws_vpc.main
  values = { id = "vpc-0123456789abcdef0" }
}
override_resource {
  target = aws_subnet.web
  values = { id = "subnet-00000000000000001", availability_zone = "us-east-1a" }
}
override_resource {
  target = aws_subnet.web_secondary
  values = { id = "subnet-00000000000000002", availability_zone = "us-east-1b" }
}
override_resource {
  target = aws_security_group.web
  values = { id = "sg-0123456789abcdef0" }
}
override_data {
  target = data.aws_subnet.autoscaling["subnet-00000000000000004"]
  values = { id = "subnet-00000000000000004", vpc_id = "vpc-0123456789abcdef0", availability_zone = "us-east-1b", map_public_ip_on_launch = false }
}

variables {
  enable_waf                        = false
  register_existing_instance        = false
  autoscaling_adoption_mode         = false
  autoscaling_use_public_subnets    = false
  alarm_notification_email          = null
  aws_region                        = "us-east-1"
  project_name                      = "tes-testes"
  availability_zone                 = "us-east-1a"
  secondary_availability_zone       = "us-east-1b"
  enable_alb                        = true
  restrict_ec2_to_alb               = false
  alb_domain_name                   = "galeria.example.com"
  alb_certificate_arn               = "arn:aws:acm:us-east-1:123456789012:certificate/00000000-0000-0000-0000-000000000000"
  alb_target_instance_id            = "i-0123456789abcdef0"
  alb_health_check_path             = "/api/health"
  enable_autoscaling                = true
  create_application_ami            = false
  autoscaling_ami_id                = "ami-0123456789abcdef0"
  autoscaling_private_subnet_ids    = ["subnet-00000000000000003", "subnet-00000000000000004"]
  autoscaling_instance_type         = "t3.small"
  autoscaling_instance_profile_name = "ec2-app-role"
  autoscaling_capacity              = { min = 1, desired = 1, max = 2 }
  autoscaling_boot_seconds          = 300
}

run "sem_email_preserva_acao_de_escala" {
  command = apply
  assert {
    condition = (
      length(aws_sns_topic.alarm_notifications) == 0 &&
      length(aws_sns_topic_subscription.alarm_email) == 0 &&
      alltrue([for alarm in aws_cloudwatch_metric_alarm.autoscaling_high :
        alarm.alarm_actions == toset([aws_autoscaling_policy.scale_out[0].arn])
      ])
    )
    error_message = "Sem e-mail, nenhuma assinatura deve existir e a ação de escala deve ser mantida."
  }
}

run "email_preserva_escala_e_restringe_publicacao" {
  command = apply
  variables {
    alarm_notification_email = "responsavel@example.com"
    alb_alarm_action_arns    = ["arn:aws:sns:us-east-1:123456789012:existing-topic"]
  }
  assert {
    condition = (
      aws_sns_topic_subscription.alarm_email[0].protocol == "email" &&
      aws_sns_topic_subscription.alarm_email[0].endpoint == "responsavel@example.com" &&
      alltrue([for alarm in aws_cloudwatch_metric_alarm.alb :
        alarm.alarm_actions == toset(concat(var.alb_alarm_action_arns, [aws_sns_topic.alarm_notifications[0].arn])) &&
        contains(alarm.ok_actions, aws_sns_topic.alarm_notifications[0].arn)
      ]) &&
      alltrue([for alarm in aws_cloudwatch_metric_alarm.autoscaling_high :
        alarm.alarm_actions == toset([aws_autoscaling_policy.scale_out[0].arn, aws_sns_topic.alarm_notifications[0].arn]) &&
        alarm.ok_actions == toset([aws_sns_topic.alarm_notifications[0].arn])
      ])
    )
    error_message = "O e-mail deve receber falhas e recuperação, preservando as ações existentes e a política de escala."
  }
  assert {
    condition = (
      jsondecode(aws_sns_topic_policy.alarm_notifications[0].policy).Statement[1].Principal.Service == "cloudwatch.amazonaws.com" &&
      jsondecode(aws_sns_topic_policy.alarm_notifications[0].policy).Statement[1].Condition.StringEquals["aws:SourceAccount"] == "123456789012" &&
      jsondecode(aws_sns_topic_policy.alarm_notifications[0].policy).Statement[1].Condition.ArnLike["aws:SourceArn"] == "arn:aws:cloudwatch:us-east-1:123456789012:alarm:tes-testes-*"
    )
    error_message = "Somente o CloudWatch dos alarmes deste projeto e conta deve receber permissão de publicação pelo serviço."
  }
}
