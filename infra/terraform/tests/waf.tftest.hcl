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

  mock_resource "aws_wafv2_web_acl" {
    defaults = {
      arn = "arn:aws:wafv2:us-east-1:123456789012:regional/webacl/tes-web-acl/00000000-0000-0000-0000-000000000000"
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
  enable_waf                     = false
  waf_mode                       = "count"
  restrict_ec2_to_alb            = false
  alb_domain_name                = "galeria.example.com"
  alb_certificate_arn            = "arn:aws:acm:us-east-1:123456789012:certificate/00000000-0000-0000-0000-000000000000"
  alb_target_instance_id         = "i-0123456789abcdef0"
  alb_health_check_path          = "/api/health"
}

run "waf_observa_sem_bloquear" {
  command = apply

  variables {
    enable_waf = true
  }

  assert {
    condition = (
      aws_wafv2_web_acl.web[0].scope == "REGIONAL" &&
      length(aws_wafv2_web_acl.web[0].default_action[0].allow) == 1 &&
      length(aws_wafv2_web_acl.web[0].rule) == 3 &&
      aws_wafv2_web_acl_association.alb[0].resource_arn == aws_lb.web[0].arn &&
      aws_wafv2_web_acl_association.alb[0].web_acl_arn == aws_wafv2_web_acl.web[0].arn &&
      alltrue([for rule in aws_wafv2_web_acl.web[0].rule :
        rule.name == "rate_limit" ? length(rule.action[0].count) == 1 : length(rule.override_action[0].count) == 1
      ])
    )
    error_message = "O WAF deve ser regional, associado ao ALB e observar todas as regras sem bloquear na configuração inicial."
  }

  assert {
    condition = (
      toset(flatten([for rule in aws_wafv2_web_acl.web[0].rule : [
        for group in rule.statement[0].managed_rule_group_statement : group.name
      ]])) == toset(["AWSManagedRulesCommonRuleSet", "AWSManagedRulesKnownBadInputsRuleSet"]) &&
      alltrue([for rule in aws_wafv2_web_acl.web[0].rule :
        rule.name != "rate_limit" ? true : (
          rule.priority == 0 &&
          rule.statement[0].rate_based_statement[0].aggregate_key_type == "IP" &&
          rule.statement[0].rate_based_statement[0].evaluation_window_sec == 300 &&
          rule.statement[0].rate_based_statement[0].limit == var.waf_rate_limit
        )
      ])
    )
    error_message = "As regras devem cobrir ameaças comuns, entradas conhecidas e excesso por IP de origem, sem confiar em cabeçalho fornecido pelo cliente."
  }

  assert {
    condition = (
      aws_wafv2_web_acl.web[0].visibility_config[0].cloudwatch_metrics_enabled &&
      !aws_wafv2_web_acl.web[0].visibility_config[0].sampled_requests_enabled &&
      alltrue([for rule in aws_wafv2_web_acl.web[0].rule :
        rule.visibility_config[0].cloudwatch_metrics_enabled && !rule.visibility_config[0].sampled_requests_enabled
      ])
    )
    error_message = "O WAF deve publicar métricas, mantendo a amostragem de requisições desativada."
  }
}

run "waf_aplica_bloqueios" {
  command = apply

  variables {
    enable_waf     = true
    waf_mode       = "block"
    waf_rate_limit = 1000
  }

  assert {
    condition = alltrue([for rule in aws_wafv2_web_acl.web[0].rule :
      rule.name == "rate_limit" ? (
        length(rule.action[0].count) == 0 &&
        rule.action[0].block[0].custom_response[0].response_code == 429 &&
        rule.statement[0].rate_based_statement[0].limit == 1000
        ) : (
        length(rule.override_action[0].count) == 0 &&
        length(rule.override_action[0].none) == 1
      )
    ])
    error_message = "No modo block, os grupos devem usar suas ações nativas e o excesso de requisições deve responder 429."
  }
}

run "waf_desativado_remove_associacao" {
  command = plan

  assert {
    condition = (
      length(aws_wafv2_web_acl.web) == 0 &&
      length(aws_wafv2_web_acl_association.alb) == 0 &&
      length(aws_lb.web) == 1 &&
      output.waf_web_acl_arn == null
    )
    error_message = "Desativar o WAF deve remover a associação e a Web ACL, preservando o ALB configurado."
  }
}

run "recusar_waf_sem_alb" {
  command = plan

  variables {
    enable_alb = false
    enable_waf = true
  }

  expect_failures = [aws_wafv2_web_acl.web]
}

run "recusar_modo_waf_invalido" {
  command = plan

  variables {
    waf_mode = "invalido"
  }

  expect_failures = [var.waf_mode]
}

run "recusar_limiar_waf_invalido" {
  command = plan

  variables {
    waf_rate_limit = 0
  }

  expect_failures = [var.waf_rate_limit]
}
