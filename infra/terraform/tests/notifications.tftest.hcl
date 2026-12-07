# Apenas recursos simulados: nenhum ALB, alarme ou chamada AWS real.
mock_provider "aws" {
  mock_resource "aws_sns_topic" {
    defaults = { arn = "arn:aws:sns:us-east-1:123456789012:tes-testes-alarm-notifications" }
  }
  mock_resource "aws_subnet" {
    defaults = { availability_zone = "us-east-1a" }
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
    defaults = {
      arn = "arn:aws:elasticloadbalancing:us-east-1:123456789012:listener/app/tes-alb/1234567890123456/1234567890123456"
    }
  }

  mock_data "aws_instance" {
    defaults = {
      id                     = "i-0123456789abcdef0"
      subnet_id              = "subnet-0123456789abcdef0"
      vpc_security_group_ids = ["sg-0123456789abcdef0"]
    }
  }
}

override_resource {
  target = aws_subnet.web
  values = { id = "subnet-0123456789abcdef0" }
}

override_resource {
  target = aws_security_group.web
  values = { id = "sg-0123456789abcdef0" }
}

variables {
  aws_region                  = "us-east-1"
  project_name                = "tes-testes"
  availability_zone           = "us-east-1a"
  secondary_availability_zone = "us-east-1b"
  enable_alb                  = true
  alb_domain_name             = "galeria.example.com"
  alb_certificate_arn         = "arn:aws:acm:us-east-1:123456789012:certificate/00000000-0000-0000-0000-000000000000"
  alb_target_instance_id      = "i-0123456789abcdef0"
}

run "sem_email_nao_cria_assinatura" {
  command = apply
  assert {
    condition     = length(aws_sns_topic.alarm_notifications) == 0 && length(aws_sns_topic_subscription.alarm_email) == 0
    error_message = "Sem e-mail não deve haver tópico nem assinatura."
  }
}

run "email_notifica_alarmes_e_restringe_publicacao" {
  command = apply
  variables { alarm_notification_email = "responsavel@example.com" }
  assert {
    condition = (
      aws_sns_topic_subscription.alarm_email[0].protocol == "email" &&
      alltrue([for alarm in aws_cloudwatch_metric_alarm.alb : contains(alarm.alarm_actions, aws_sns_topic.alarm_notifications[0].arn)]) &&
      jsondecode(aws_sns_topic_policy.alarm_notifications[0].policy).Statement[1].Condition.StringEquals["aws:SourceAccount"] == "123456789012"
    )
    error_message = "Os alarmes devem publicar no SNS com publicação restrita à conta."
  }
}
