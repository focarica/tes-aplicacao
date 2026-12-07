locals {
  autoscaling_name           = "${var.project_name}-app-asg"
  autoscaling_image_id       = var.autoscaling_ami_id != null ? var.autoscaling_ami_id : try(aws_ami_from_instance.application[0].id, null)
  autoscaling_ami_configured = var.enable_autoscaling && (var.autoscaling_ami_id != null || var.create_application_ami)
  autoscaling_subnet_ids     = var.autoscaling_use_public_subnets ? [aws_subnet.web.id, aws_subnet.web_secondary.id] : var.autoscaling_private_subnet_ids
  autoscaling_initial_min    = var.autoscaling_adoption_mode ? 0 : var.autoscaling_capacity.min
  autoscaling_metrics = {
    cpu    = { namespace = "AWS/EC2", metric_name = "CPUUtilization" }
    memory = { namespace = "CWAgent", metric_name = "mem_used_percent" }
  }
}

data "aws_ami" "application" {
  count  = local.autoscaling_ami_configured ? 1 : 0
  owners = ["self"]

  filter {
    name   = "image-id"
    values = [local.autoscaling_image_id]
  }
}

data "aws_subnet" "autoscaling" {
  for_each = var.enable_autoscaling && !var.autoscaling_use_public_subnets ? toset(var.autoscaling_private_subnet_ids) : toset([])
  id       = each.value
}

resource "aws_security_group" "autoscaling" {
  count       = var.enable_autoscaling ? 1 : 0
  name        = "${var.project_name}-sg-autoscaling"
  description = "Application instances: HTTPS from ALB only"
  vpc_id      = aws_vpc.main.id
  tags        = { Name = "${var.project_name}-sg-autoscaling" }
}

resource "aws_vpc_security_group_ingress_rule" "autoscaling_from_alb" {
  count = var.enable_autoscaling && var.enable_alb ? 1 : 0

  security_group_id            = aws_security_group.autoscaling[0].id
  referenced_security_group_id = aws_security_group.alb[0].id
  description                  = "Application HTTPS and health checks from ALB"
  ip_protocol                  = "tcp"
  from_port                    = 443
  to_port                      = 443
}

resource "aws_vpc_security_group_egress_rule" "alb_to_autoscaling" {
  count = var.enable_autoscaling && var.enable_alb ? 1 : 0

  security_group_id            = aws_security_group.alb[0].id
  referenced_security_group_id = aws_security_group.autoscaling[0].id
  description                  = "HTTPS to Auto Scaling instances"
  ip_protocol                  = "tcp"
  from_port                    = 443
  to_port                      = 443
}

resource "aws_vpc_security_group_egress_rule" "autoscaling_outbound" {
  count = var.enable_autoscaling ? 1 : 0

  security_group_id = aws_security_group.autoscaling[0].id
  description       = "Outbound access to AWS APIs and dependencies"
  ip_protocol       = "-1"
  cidr_ipv4         = "0.0.0.0/0"
}

resource "aws_launch_template" "application" {
  count = var.enable_autoscaling ? 1 : 0

  name_prefix            = "${var.project_name}-app-"
  image_id               = local.autoscaling_image_id
  instance_type          = var.autoscaling_instance_type
  update_default_version = true

  iam_instance_profile {
    name = var.autoscaling_instance_profile_name
  }

  network_interfaces {
    device_index                = 0
    associate_public_ip_address = var.autoscaling_use_public_subnets
    delete_on_termination       = true
    security_groups             = [aws_security_group.autoscaling[0].id]
  }

  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
    instance_metadata_tags      = "disabled"
  }

  monitoring {
    enabled = true
  }

  block_device_mappings {
    device_name = local.autoscaling_ami_configured ? data.aws_ami.application[0].root_device_name : "/dev/sda1"

    ebs {
      encrypted             = true
      volume_type           = "gp3"
      delete_on_termination = true
    }
  }

  user_data = base64encode(replace(templatefile("${path.module}/templates/autoscaling-user-data.sh.tftpl", {
    cloudwatch_config = file("${path.module}/../autoscaling/cloudwatch-agent.json")
  }), "\r\n", "\n"))

  tag_specifications {
    resource_type = "volume"
    tags          = { Name = "${var.project_name}-app", Project = var.project_name, ManagedBy = "Terraform" }
  }

  lifecycle {
    create_before_destroy = true

    precondition {
      condition     = var.enable_alb && (var.autoscaling_ami_id != null || var.create_application_ami)
      error_message = "Ative o ALB e informe uma AMI própria com aplicação preparada antes do Auto Scaling."
    }

    precondition {
      condition = !local.autoscaling_ami_configured ? true : (
        data.aws_ami.application[0].architecture == "x86_64" &&
        data.aws_ami.application[0].root_device_type == "ebs" &&
        data.aws_ami.application[0].state == "available"
      )
      error_message = "A AMI deve pertencer à conta, estar disponível e usar x86_64 com disco raiz EBS."
    }
  }
}

resource "aws_autoscaling_group" "application" {
  count = var.enable_autoscaling ? 1 : 0

  name                      = local.autoscaling_name
  min_size                  = local.autoscaling_initial_min
  desired_capacity          = var.autoscaling_adoption_mode ? 0 : var.autoscaling_capacity.desired
  max_size                  = var.autoscaling_capacity.max
  vpc_zone_identifier       = local.autoscaling_subnet_ids
  target_group_arns         = var.enable_alb ? [aws_lb_target_group.web[0].arn] : []
  health_check_type         = var.autoscaling_adoption_mode ? "EC2" : "ELB"
  health_check_grace_period = var.autoscaling_boot_seconds
  default_instance_warmup   = var.autoscaling_boot_seconds
  min_elb_capacity          = local.autoscaling_initial_min
  wait_for_capacity_timeout = "10m"
  termination_policies      = ["OldestLaunchTemplate"]
  suspended_processes = var.autoscaling_adoption_mode ? [
    "Launch", "Terminate", "AlarmNotification", "AZRebalance",
    "ReplaceUnhealthy", "InstanceRefresh", "ScheduledActions",
  ] : []

  launch_template {
    id      = aws_launch_template.application[0].id
    version = tostring(aws_launch_template.application[0].latest_version)
  }

  dynamic "tag" {
    for_each = { Name = "${var.project_name}-app", Project = var.project_name, ManagedBy = "Terraform" }
    content {
      key                 = tag.key
      value               = tag.value
      propagate_at_launch = true
    }
  }

  depends_on = [
    aws_vpc_security_group_ingress_rule.autoscaling_from_alb,
    aws_vpc_security_group_egress_rule.alb_to_autoscaling,
    aws_vpc_security_group_egress_rule.autoscaling_outbound,
    aws_lb_listener_rule.application,
  ]

  lifecycle {
    # As políticas alteram esse valor; um apply comum não deve desfazer a escala.
    ignore_changes = [desired_capacity]

    precondition {
      condition     = var.autoscaling_adoption_mode || !var.register_existing_instance
      error_message = "Enquanto a EC2 estiver registrada manualmente, inicie pelo modo de adoção para não criar capacidade extra."
    }

    precondition {
      condition = var.autoscaling_use_public_subnets ? length(var.autoscaling_private_subnet_ids) == 0 : (
        length(var.autoscaling_private_subnet_ids) == 2 &&
        length(toset([for subnet in data.aws_subnet.autoscaling : subnet.availability_zone])) == 2 &&
        alltrue([for subnet in data.aws_subnet.autoscaling :
          subnet.vpc_id == aws_vpc.main.id &&
          !subnet.map_public_ip_on_launch &&
          contains([aws_subnet.web.availability_zone, aws_subnet.web_secondary.availability_zone], subnet.availability_zone) &&
          !contains([aws_subnet.web.id, aws_subnet.web_secondary.id], subnet.id)
        ])
      )
      error_message = "No modo público, deixe a lista privada vazia. No modo privado, informe duas sub-redes da VPC em zonas diferentes atendidas pelo ALB, sem IP público automático, e confira as rotas de saída."
    }
  }
}

resource "aws_autoscaling_policy" "scale_out" {
  count = var.enable_autoscaling ? 1 : 0

  name                      = "${var.project_name}-add-instance"
  autoscaling_group_name    = aws_autoscaling_group.application[0].name
  policy_type               = "StepScaling"
  adjustment_type           = "ChangeInCapacity"
  metric_aggregation_type   = "Maximum"
  estimated_instance_warmup = var.autoscaling_boot_seconds

  step_adjustment {
    metric_interval_lower_bound = 0
    scaling_adjustment          = 1
  }
}

resource "aws_cloudwatch_metric_alarm" "autoscaling_high" {
  for_each = var.enable_autoscaling ? local.autoscaling_metrics : {}

  alarm_name          = "${var.project_name}-asg-${each.key}-high"
  alarm_description   = "Add one ASG instance when ${each.key} exceeds 80 percent for two minutes"
  actions_enabled     = !var.autoscaling_adoption_mode
  namespace           = each.value.namespace
  metric_name         = each.value.metric_name
  statistic           = "Maximum"
  comparison_operator = "GreaterThanThreshold"
  threshold           = 80
  period              = 60
  evaluation_periods  = 2
  datapoints_to_alarm = 2
  treat_missing_data  = "missing"
  dimensions          = { AutoScalingGroupName = aws_autoscaling_group.application[0].name }
  alarm_actions       = concat([aws_autoscaling_policy.scale_out[0].arn], local.alarm_notification_actions)
  ok_actions          = local.alarm_notification_actions
}
