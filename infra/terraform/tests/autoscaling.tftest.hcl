# Provedor simulado: nenhum grupo ou EC2 é criado na AWS.
mock_provider "aws" {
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

run "desativado_preserva_alb_e_ec2_manual" {
  command = apply
  variables {
    enable_autoscaling         = false
    register_existing_instance = true
  }

  assert {
    condition = (
      length(aws_launch_template.application) == 0 && length(aws_autoscaling_group.application) == 0 &&
      length(aws_security_group.autoscaling) == 0 && length(aws_cloudwatch_metric_alarm.autoscaling_high) == 0 &&
      length(aws_autoscaling_policy.scale_out) == 0 && length(data.aws_ami.application) == 0 &&
      length(data.aws_subnet.autoscaling) == 0 && length(aws_lb.web) == 1 &&
      length(aws_lb_target_group_attachment.web) == 1 && output.autoscaling_group_name == null &&
      length(aws_ami_from_instance.application) == 0
    )
    error_message = "Desativado não deve consultar AMI ou rede privada, criar escala ou remover o ALB e a EC2 existentes."
  }
}

run "novas_instancias_isoladas_e_template_seguro" {
  command = apply

  assert {
    condition = (
      !aws_launch_template.application[0].network_interfaces[0].associate_public_ip_address &&
      aws_launch_template.application[0].network_interfaces[0].security_groups == toset([aws_security_group.autoscaling[0].id]) &&
      aws_launch_template.application[0].metadata_options[0].http_tokens == "required" &&
      aws_launch_template.application[0].metadata_options[0].http_put_response_hop_limit == 1 &&
      aws_launch_template.application[0].monitoring[0].enabled &&
      aws_launch_template.application[0].iam_instance_profile[0].name == "ec2-app-role" &&
      alltrue([for disk in aws_launch_template.application[0].block_device_mappings :
        disk.ebs[0].encrypted && disk.ebs[0].delete_on_termination && disk.ebs[0].volume_type == "gp3"
      ]) &&
      aws_vpc_security_group_ingress_rule.autoscaling_from_alb[0].referenced_security_group_id == aws_security_group.alb[0].id &&
      aws_vpc_security_group_ingress_rule.autoscaling_from_alb[0].from_port == 443 &&
      aws_vpc_security_group_ingress_rule.autoscaling_from_alb[0].to_port == 443 &&
      aws_vpc_security_group_egress_rule.alb_to_autoscaling[0].referenced_security_group_id == aws_security_group.autoscaling[0].id
    )
    error_message = "As novas instâncias precisam de IMDSv2, disco criptografado e HTTPS só do ALB, sem IP público."
  }

  assert {
    condition = (
      aws_autoscaling_group.application[0].vpc_zone_identifier == toset(var.autoscaling_private_subnet_ids) &&
      aws_autoscaling_group.application[0].target_group_arns == toset([aws_lb_target_group.web[0].arn]) &&
      aws_autoscaling_group.application[0].health_check_type == "ELB" &&
      aws_autoscaling_group.application[0].health_check_grace_period == 300 &&
      aws_autoscaling_group.application[0].default_instance_warmup == 300 &&
      aws_autoscaling_group.application[0].min_size == 1 && aws_autoscaling_group.application[0].max_size == 2 &&
      aws_autoscaling_group.application[0].launch_template[0].version == "1" &&
      startswith(base64decode(aws_launch_template.application[0].user_data), "#!/bin/bash\n") &&
      !strcontains(base64decode(aws_launch_template.application[0].user_data), "\r") &&
      strcontains(base64decode(aws_launch_template.application[0].user_data), "$${aws:AutoScalingGroupName}")
    )
    error_message = "O ASG deve usar duas sub-redes, o ALB, versão fixa do template e inicialização com a dimensão correta de memória."
  }
}

run "cpu_ou_ram_acima_de_80_adicionam_capacidade" {
  command = apply

  assert {
    condition = (
      length(aws_cloudwatch_metric_alarm.autoscaling_high) == 2 &&
      aws_cloudwatch_metric_alarm.autoscaling_high["cpu"].namespace == "AWS/EC2" &&
      aws_cloudwatch_metric_alarm.autoscaling_high["cpu"].metric_name == "CPUUtilization" &&
      aws_cloudwatch_metric_alarm.autoscaling_high["memory"].namespace == "CWAgent" &&
      aws_cloudwatch_metric_alarm.autoscaling_high["memory"].metric_name == "mem_used_percent" &&
      alltrue([for alarm in aws_cloudwatch_metric_alarm.autoscaling_high :
        alarm.threshold == 80 && alarm.comparison_operator == "GreaterThanThreshold" &&
        alarm.statistic == "Maximum" && alarm.period == 60 && alarm.evaluation_periods == 2 &&
        alarm.datapoints_to_alarm == 2 && alarm.treat_missing_data == "missing" &&
        alarm.dimensions == tomap({ AutoScalingGroupName = aws_autoscaling_group.application[0].name }) &&
        alarm.alarm_actions == toset([aws_autoscaling_policy.scale_out[0].arn])
      ]) &&
      aws_autoscaling_policy.scale_out[0].metric_aggregation_type == "Maximum" &&
      one(aws_autoscaling_policy.scale_out[0].step_adjustment).scaling_adjustment == 1 &&
      aws_autoscaling_policy.scale_out[0].estimated_instance_warmup == 300
    )
    error_message = "CPU e RAM devem disparar separadamente a mesma política de +1, sem diluir um servidor sobrecarregado na média do grupo."
  }
}

run "recusar_asg_sem_alb" {
  command = plan
  variables { enable_alb = false }
  expect_failures = [aws_launch_template.application]
}

run "recusar_ami_nao_configurada" {
  command = plan
  variables { autoscaling_ami_id = null }
  expect_failures = [aws_launch_template.application]
}

run "recusar_ami_incompativel" {
  command = plan
  override_data {
    target = data.aws_ami.application[0]
    values = { architecture = "arm64", root_device_type = "ebs", root_device_name = "/dev/sda1", state = "available" }
  }
  expect_failures = [aws_launch_template.application]
}

run "recusar_subredes_publicas_do_alb" {
  command = plan
  variables { autoscaling_private_subnet_ids = ["subnet-00000000000000001", "subnet-00000000000000002"] }
  expect_failures = [aws_autoscaling_group.application]
}

run "recusar_subredes_na_mesma_zona" {
  command = plan
  override_data {
    target = data.aws_subnet.autoscaling["subnet-00000000000000004"]
    values = { id = "subnet-00000000000000004", vpc_id = "vpc-0123456789abcdef0", availability_zone = "us-east-1a", map_public_ip_on_launch = false }
  }
  expect_failures = [aws_autoscaling_group.application]
}

run "recusar_subrede_em_outra_vpc" {
  command = plan
  override_data {
    target = data.aws_subnet.autoscaling["subnet-00000000000000003"]
    values = { id = "subnet-00000000000000003", vpc_id = "vpc-00000000000000000", availability_zone = "us-east-1a", map_public_ip_on_launch = false }
  }
  expect_failures = [aws_autoscaling_group.application]
}

run "recusar_zona_fora_do_alb" {
  command = plan
  override_data {
    target = data.aws_subnet.autoscaling["subnet-00000000000000004"]
    values = { id = "subnet-00000000000000004", vpc_id = "vpc-0123456789abcdef0", availability_zone = "us-east-1c", map_public_ip_on_launch = false }
  }
  expect_failures = [aws_autoscaling_group.application]
}

run "recusar_capacidade_incoerente" {
  command = plan
  variables { autoscaling_capacity = { min = 2, desired = 1, max = 3 } }
  expect_failures = [var.autoscaling_capacity]
}

run "recusar_subrede_duplicada" {
  command = plan
  variables { autoscaling_private_subnet_ids = ["subnet-00000000000000003", "subnet-00000000000000003"] }
  expect_failures = [var.autoscaling_private_subnet_ids]
}

run "capturar_ami_sem_criar_instancias" {
  command = apply

  variables {
    create_application_ami     = true
    application_ami_name       = "tes-app-test-v1"
    enable_autoscaling         = false
    register_existing_instance = true
    autoscaling_ami_id         = null
  }

  assert {
    condition = (
      aws_ami_from_instance.application[0].source_instance_id == var.alb_target_instance_id &&
      aws_ami_from_instance.application[0].name == "tes-app-test-v1" &&
      !aws_ami_from_instance.application[0].snapshot_without_reboot &&
      output.application_ami_id == aws_ami_from_instance.application[0].id &&
      length(aws_launch_template.application) == 0 && length(aws_autoscaling_group.application) == 0
    )
    error_message = "A captura deve usar a EC2 indicada com reinício para consistência, sem ligar o Auto Scaling."
  }
}

run "usar_ami_capturada_no_launch_template" {
  command = apply

  variables {
    create_application_ami = true
    application_ami_name   = "tes-app-test-v1"
    autoscaling_ami_id     = null
  }

  assert {
    condition     = aws_launch_template.application[0].image_id == aws_ami_from_instance.application[0].id
    error_message = "Sem AMI externa informada, o Launch Template deve usar automaticamente o ID capturado pelo Terraform."
  }
}
