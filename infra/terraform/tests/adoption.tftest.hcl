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
variables {
  enable_waf                        = false
  register_existing_instance        = true
  autoscaling_adoption_mode         = true
  autoscaling_use_public_subnets    = true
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
  autoscaling_private_subnet_ids    = []
  autoscaling_instance_type         = "t3.small"
  autoscaling_instance_profile_name = "ec2-app-role"
  autoscaling_capacity              = { min = 1, desired = 1, max = 2 }
  autoscaling_boot_seconds          = 300
}

run "adocao_comeca_vazia_e_impede_escala" {
  command = apply
  assert {
    condition = (
      aws_autoscaling_group.application[0].min_size == 0 &&
      aws_autoscaling_group.application[0].desired_capacity == 0 &&
      aws_autoscaling_group.application[0].max_size == 2 &&
      aws_autoscaling_group.application[0].min_elb_capacity == 0 &&
      aws_autoscaling_group.application[0].health_check_type == "EC2" &&
      alltrue([for process in ["Launch", "Terminate", "AlarmNotification", "AZRebalance", "ReplaceUnhealthy"] :
        contains(aws_autoscaling_group.application[0].suspended_processes, process)
      ]) &&
      alltrue([for alarm in aws_cloudwatch_metric_alarm.autoscaling_high : !alarm.actions_enabled]) &&
      length(aws_lb_target_group_attachment.web) == 1
    )
    error_message = "A adoção deve começar sem novas EC2, sem ações automáticas e mantendo o registro atual."
  }
  assert {
    condition = (
      aws_launch_template.application[0].network_interfaces[0].associate_public_ip_address &&
      aws_autoscaling_group.application[0].vpc_zone_identifier == toset([aws_subnet.web.id, aws_subnet.web_secondary.id]) &&
      length(data.aws_subnet.autoscaling) == 0 &&
      aws_vpc_security_group_ingress_rule.autoscaling_from_alb[0].referenced_security_group_id == aws_security_group.alb[0].id &&
      aws_vpc_security_group_ingress_rule.autoscaling_from_alb[0].from_port == 443 &&
      length(aws_vpc_security_group_ingress_rule.ssh) == 0
    )
    error_message = "O modo público deve usar as sub-redes existentes e manter HTTPS somente do ALB, sem abrir SSH."
  }
}

run "recusar_ativacao_antes_da_transferencia_do_registro" {
  command = plan
  variables { autoscaling_adoption_mode = false }
  expect_failures = [aws_autoscaling_group.application]
}

run "recusar_ids_privados_no_modo_publico" {
  command = plan
  variables { autoscaling_private_subnet_ids = ["subnet-00000000000000003", "subnet-00000000000000004"] }
  expect_failures = [aws_autoscaling_group.application]
}

run "apos_adocao_asg_assume_destinos_sem_consultar_ec2_antiga" {
  command = apply
  variables {
    autoscaling_adoption_mode  = false
    register_existing_instance = false
    alb_target_instance_id     = null
  }
  assert {
    condition = (
      length(data.aws_instance.alb_target) == 0 &&
      length(aws_lb_target_group_attachment.web) == 0 &&
      aws_autoscaling_group.application[0].min_size == 1 &&
      aws_autoscaling_group.application[0].max_size == 2 &&
      aws_autoscaling_group.application[0].health_check_type == "ELB" &&
      length(aws_autoscaling_group.application[0].suspended_processes) == 0 &&
      alltrue([for alarm in aws_cloudwatch_metric_alarm.autoscaling_high : alarm.actions_enabled])
    )
    error_message = "Após a transferência, o grupo deve assumir os destinos e os alarmes sem depender da EC2 original."
  }
}
