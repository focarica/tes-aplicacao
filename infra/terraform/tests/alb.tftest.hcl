# Apenas recursos simulados: nenhum ALB, WAF, alarme ou chamada AWS real.
mock_provider "aws" {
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
  enable_waf                     = false
  register_existing_instance     = true
  autoscaling_adoption_mode      = false
  autoscaling_use_public_subnets = false
  alarm_notification_email       = null
  aws_region                     = "us-east-1"
  project_name                   = "tes-testes"
  availability_zone              = "us-east-1a"
  secondary_availability_zone    = "us-east-1b"
  enable_alb                     = true
  enable_autoscaling             = false
  create_application_ami         = false
  restrict_ec2_to_alb            = false
  alb_domain_name                = "galeria.example.com"
  alb_certificate_arn            = "arn:aws:acm:us-east-1:123456789012:certificate/00000000-0000-0000-0000-000000000000"
  alb_target_instance_id         = "i-0123456789abcdef0"
  alb_health_check_path          = "/api/health"
}

run "rede_sem_alb" {
  command = plan

  variables {
    enable_alb             = false
    alb_domain_name        = null
    alb_certificate_arn    = null
    alb_target_instance_id = null
  }

  assert {
    condition = (
      length(aws_lb.web) == 0 &&
      length(aws_security_group.alb) == 0 &&
      length(aws_lb_listener.http) == 0 &&
      length(aws_lb_listener.https) == 0 &&
      length(aws_lb_target_group.web) == 0 &&
      length(aws_lb_target_group_attachment.web) == 0 &&
      length(aws_cloudwatch_metric_alarm.alb) == 0 &&
      length(data.aws_instance.alb_target) == 0 &&
      length(aws_vpc_security_group_ingress_rule.web) == 2 &&
      length(aws_vpc_security_group_ingress_rule.web_from_alb) == 0 &&
      output.alb_dns_name == null
    )
    error_message = "Com o ALB desativado, apenas a rede original deve ser gerenciada, sem consultar a EC2."
  }
}

run "alb_https_saude_e_alarmes" {
  command = apply

  assert {
    condition = (
      !aws_lb.web[0].internal &&
      aws_lb.web[0].load_balancer_type == "application" &&
      aws_lb.web[0].drop_invalid_header_fields &&
      toset(aws_lb.web[0].subnets) == toset([aws_subnet.web.id, aws_subnet.web_secondary.id]) &&
      toset(aws_lb.web[0].security_groups) == toset([aws_security_group.alb[0].id]) &&
      aws_lb_target_group.web[0].protocol == "HTTPS" &&
      aws_lb_target_group.web[0].port == 443 &&
      aws_lb_target_group.web[0].vpc_id == aws_vpc.main.id &&
      aws_lb_target_group_attachment.web[0].target_id == var.alb_target_instance_id &&
      aws_lb_target_group_attachment.web[0].target_group_arn == aws_lb_target_group.web[0].arn
    )
    error_message = "O ALB deve usar as duas sub-redes e encaminhar HTTPS à EC2 existente na VPC."
  }

  assert {
    condition = (
      aws_lb_target_group.web[0].health_check[0].protocol == "HTTPS" &&
      aws_lb_target_group.web[0].health_check[0].port == "traffic-port" &&
      aws_lb_target_group.web[0].health_check[0].path == "/api/health" &&
      aws_lb_target_group.web[0].health_check[0].matcher == "200" &&
      aws_lb_target_group.web[0].health_check[0].interval == 30 &&
      aws_lb_target_group.web[0].health_check[0].timeout == 5 &&
      aws_lb_target_group.web[0].health_check[0].unhealthy_threshold == 2
    )
    error_message = "O health check deve chegar ao Next.js via nginx HTTPS, exigindo 200 e falhas consecutivas."
  }

  assert {
    condition = (
      aws_lb_listener.http[0].default_action[0].type == "redirect" &&
      aws_lb_listener.http[0].default_action[0].redirect[0].protocol == "HTTPS" &&
      aws_lb_listener.http[0].default_action[0].redirect[0].host == var.alb_domain_name &&
      aws_lb_listener.https[0].certificate_arn == var.alb_certificate_arn &&
      aws_lb_listener.https[0].ssl_policy == "ELBSecurityPolicy-TLS13-1-2-Res-PQ-2025-09" &&
      aws_lb_listener.https[0].default_action[0].fixed_response[0].status_code == "404" &&
      length(aws_lb_listener_rule.health_not_public) == 2 &&
      aws_lb_listener_rule.health_not_public["https"].priority < aws_lb_listener_rule.application[0].priority &&
      alltrue([for rule in aws_lb_listener_rule.health_not_public :
        toset(one(one(rule.condition).path_pattern).values) == toset(["/api/health", "/api/health/*"]) &&
        rule.action[0].fixed_response[0].status_code == "404"
      ]) &&
      toset(one(one(aws_lb_listener_rule.application[0].condition).host_header).values) == toset([var.alb_domain_name]) &&
      aws_lb_listener_rule.application[0].action[0].target_group_arn == aws_lb_target_group.web[0].arn
    )
    error_message = "O listener deve exigir HTTPS, bloquear saúde pública antes do encaminhamento e aceitar somente o domínio configurado."
  }

  assert {
    condition = (
      length(aws_vpc_security_group_ingress_rule.web) == 2 &&
      toset([for rule in aws_vpc_security_group_ingress_rule.alb : rule.from_port]) == toset([80, 443]) &&
      aws_vpc_security_group_ingress_rule.web_from_alb[0].from_port == 443 &&
      aws_vpc_security_group_ingress_rule.web_from_alb[0].security_group_id == aws_security_group.web.id &&
      aws_vpc_security_group_ingress_rule.web_from_alb[0].referenced_security_group_id == aws_security_group.alb[0].id &&
      aws_vpc_security_group_egress_rule.alb_to_web[0].referenced_security_group_id == aws_security_group.web.id &&
      aws_vpc_security_group_egress_rule.alb_to_web[0].from_port == 443 &&
      aws_vpc_security_group_egress_rule.alb_to_web[0].to_port == 443
    )
    error_message = "A preparação deve preservar o acesso atual e limitar a comunicação do ALB com a EC2 à porta 443."
  }

  assert {
    condition = (
      length(aws_cloudwatch_metric_alarm.alb) == 4 &&
      aws_cloudwatch_metric_alarm.alb["unhealthy_targets"].statistic == "Minimum" &&
      aws_cloudwatch_metric_alarm.alb["no_healthy_targets"].comparison_operator == "LessThanThreshold" &&
      aws_cloudwatch_metric_alarm.alb["no_healthy_targets"].threshold == 1 &&
      aws_cloudwatch_metric_alarm.alb["no_healthy_targets"].treat_missing_data == "breaching" &&
      aws_cloudwatch_metric_alarm.alb["alb_5xx"].metric_name == "HTTPCode_ELB_5XX_Count" &&
      aws_cloudwatch_metric_alarm.alb["application_5xx"].metric_name == "HTTPCode_Target_5XX_Count" &&
      aws_cloudwatch_metric_alarm.alb["alb_5xx"].statistic == "Sum" &&
      !contains(keys(aws_cloudwatch_metric_alarm.alb["alb_5xx"].dimensions), "TargetGroup") &&
      aws_cloudwatch_metric_alarm.alb["application_5xx"].dimensions["TargetGroup"] == aws_lb_target_group.web[0].arn_suffix &&
      alltrue([for alarm in aws_cloudwatch_metric_alarm.alb :
        alarm.namespace == "AWS/ApplicationELB" &&
        alarm.dimensions["LoadBalancer"] == aws_lb.web[0].arn_suffix &&
        alarm.evaluation_periods == 2 && alarm.datapoints_to_alarm == 2 &&
        length(alarm.alarm_actions) == 0
      ])
    )
    error_message = "Os alarmes devem usar dimensões publicadas pela AWS e duas amostras, sem notificações configuradas por padrão."
  }
}

run "restricao_apos_migracao" {
  command = plan

  variables {
    restrict_ec2_to_alb = true
  }

  assert {
    condition = (
      length(aws_vpc_security_group_ingress_rule.web) == 0 &&
      length(aws_vpc_security_group_ingress_rule.web_from_alb) == 1 &&
      aws_vpc_security_group_ingress_rule.web_from_alb[0].referenced_security_group_id == aws_security_group.alb[0].id
    )
    error_message = "Após a migração, a aplicação na EC2 deve receber somente HTTPS do ALB."
  }
}

run "recusar_restricao_sem_alb" {
  command = plan

  variables {
    enable_alb          = false
    restrict_ec2_to_alb = true
  }

  expect_failures = [aws_security_group.web]
}

run "recusar_alb_sem_certificado" {
  command = plan

  variables {
    alb_certificate_arn = null
  }

  expect_failures = [aws_lb.web]
}

run "recusar_alb_sem_dominio" {
  command = plan

  variables {
    alb_domain_name = null
  }

  expect_failures = [aws_lb.web]
}

run "recusar_alb_sem_instancia" {
  command = plan

  variables {
    alb_target_instance_id = null
  }

  expect_failures = [aws_lb.web]
}

run "recusar_certificado_em_outra_regiao" {
  command = plan

  variables {
    alb_certificate_arn = "arn:aws:acm:eu-west-1:123456789012:certificate/00000000-0000-0000-0000-000000000000"
  }

  expect_failures = [aws_lb.web]
}

run "recusar_instancia_em_outra_subrede" {
  command = plan

  override_data {
    target = data.aws_instance.alb_target[0]
    values = {
      subnet_id              = "subnet-99999999999999999"
      vpc_security_group_ids = ["sg-0123456789abcdef0"]
    }
  }

  expect_failures = [aws_lb.web]
}

run "recusar_instancia_sem_grupo_da_aplicacao" {
  command = plan

  override_data {
    target = data.aws_instance.alb_target[0]
    values = {
      subnet_id              = "subnet-0123456789abcdef0"
      vpc_security_group_ids = ["sg-99999999999999999"]
    }
  }

  expect_failures = [aws_lb.web]
}

run "health_check_temporario_em_pagina_publicada" {
  command = plan

  variables {
    alb_health_check_path = "/login"
  }

  assert {
    condition = (
      aws_lb_target_group.web[0].health_check[0].path == "/login" &&
      aws_lb_target_group.web[0].health_check[0].matcher == "200" &&
      aws_lb_target_group.web[0].health_check[0].protocol == "HTTPS" &&
      length(aws_lb_target_group_attachment.web) == 1 &&
      length(aws_lb_listener_rule.health_not_public) == 2
    )
    error_message = "A rota temporária deve preservar HTTPS, sucesso 200 e registro da EC2, sem retirar as restrições públicas de /api/health."
  }
}

run "recusar_url_completa_no_health_check" {
  command = plan

  variables {
    alb_health_check_path = "https://example.com/login"
  }

  expect_failures = [var.alb_health_check_path]
}
