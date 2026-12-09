locals {
  video_worker_name       = "${var.project_name}-video-worker"
  video_worker_subnet_ids = local.autoscaling_subnet_ids
  video_worker_image_id   = var.video_worker_ami_id != null ? var.video_worker_ami_id : try(data.aws_ami.video_worker_ubuntu[0].id, null)
  video_queue_metrics = {
    visible   = "ApproximateNumberOfMessagesVisible"
    in_flight = "ApproximateNumberOfMessagesNotVisible"
  }
}

data "aws_ami" "video_worker_ubuntu" {
  count       = var.enable_video_processing && var.video_worker_ami_id == null ? 1 : 0
  most_recent = true
  owners      = ["099720109477"]

  filter {
    name   = "name"
    values = ["ubuntu/images/hvm-ssd-gp3/ubuntu-noble-24.04-amd64-server-*"]
  }
}

resource "aws_iam_role" "video_worker" {
  count = var.enable_video_processing ? 1 : 0

  name = "${local.video_worker_name}-role"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect    = "Allow"
        Principal = { Service = "ec2.amazonaws.com" }
        Action    = "sts:AssumeRole"
      },
    ]
  })
}

# Permissões mínimas: ler a fila, ler os originais, gravar as versões e ler a DATABASE_URL.
resource "aws_iam_role_policy" "video_worker" {
  count = var.enable_video_processing ? 1 : 0

  name = "${local.video_worker_name}-access"
  role = aws_iam_role.video_worker[0].id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "ConsumeVideoQueue"
        Effect   = "Allow"
        Action   = ["sqs:ReceiveMessage", "sqs:DeleteMessage", "sqs:ChangeMessageVisibility", "sqs:GetQueueAttributes"]
        Resource = aws_sqs_queue.video_jobs[0].arn
      },
      {
        Sid      = "ReadOriginalUploads"
        Effect   = "Allow"
        Action   = "s3:GetObject"
        Resource = "${local.media_bucket_arn}/uploads/*"
      },
      {
        Sid      = "WriteProcessedVideos"
        Effect   = "Allow"
        Action   = "s3:PutObject"
        Resource = "${local.media_bucket_arn}/processed/*"
      },
      {
        Sid      = "ReadDatabaseUrl"
        Effect   = "Allow"
        Action   = "ssm:GetParameter"
        Resource = "arn:aws:ssm:${var.aws_region}:${data.aws_caller_identity.video[0].account_id}:parameter${var.video_worker_database_url_parameter}"
      },
    ]
  })
}

resource "aws_iam_instance_profile" "video_worker" {
  count = var.enable_video_processing ? 1 : 0

  name = "${local.video_worker_name}-profile"
  role = aws_iam_role.video_worker[0].name
}

resource "aws_security_group" "video_worker" {
  count       = var.enable_video_processing ? 1 : 0
  name        = "${var.project_name}-sg-video-worker"
  description = "Video workers: no inbound traffic"
  vpc_id      = aws_vpc.main.id
  tags        = { Name = "${var.project_name}-sg-video-worker" }
}

resource "aws_vpc_security_group_egress_rule" "video_worker_outbound" {
  count = var.enable_video_processing ? 1 : 0

  security_group_id = aws_security_group.video_worker[0].id
  description       = "Outbound access to SQS, S3, SSM, RDS and packages"
  ip_protocol       = "-1"
  cidr_ipv4         = "0.0.0.0/0"
}

resource "aws_launch_template" "video_worker" {
  count = var.enable_video_processing ? 1 : 0

  name_prefix            = "${local.video_worker_name}-"
  image_id               = local.video_worker_image_id
  instance_type          = var.video_worker_instance_type
  update_default_version = true

  iam_instance_profile {
    name = aws_iam_instance_profile.video_worker[0].name
  }

  network_interfaces {
    device_index                = 0
    associate_public_ip_address = var.autoscaling_use_public_subnets
    delete_on_termination       = true
    security_groups             = [aws_security_group.video_worker[0].id]
  }

  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
    instance_metadata_tags      = "disabled"
  }

  block_device_mappings {
    device_name = "/dev/sda1"

    ebs {
      volume_size           = 30
      encrypted             = true
      volume_type           = "gp3"
      delete_on_termination = true
    }
  }

  user_data = base64encode(replace(templatefile("${path.module}/templates/video-worker-user-data.sh.tftpl", {
    node_version           = var.video_worker_node_version
    repository_url         = var.video_worker_repository_url
    repository_ref         = var.video_worker_repository_ref
    region                 = var.aws_region
    bucket                 = var.media_bucket_name
    queue_url              = aws_sqs_queue.video_jobs[0].url
    renditions             = var.video_renditions
    database_url_parameter = var.video_worker_database_url_parameter
  }), "\r\n", "\n"))

  tag_specifications {
    resource_type = "volume"
    tags          = { Name = local.video_worker_name, Project = var.project_name, ManagedBy = "Terraform" }
  }

  lifecycle {
    create_before_destroy = true

    precondition {
      condition     = length(local.video_worker_subnet_ids) == 2
      error_message = "Os workers usam as sub-redes do Auto Scaling: ative autoscaling_use_public_subnets ou informe as duas sub-redes privadas."
    }
  }
}

resource "aws_autoscaling_group" "video_worker" {
  count = var.enable_video_processing ? 1 : 0

  name                      = "${local.video_worker_name}-asg"
  min_size                  = 0
  desired_capacity          = 0
  max_size                  = var.video_worker_max_instances
  vpc_zone_identifier       = local.video_worker_subnet_ids
  health_check_type         = "EC2"
  health_check_grace_period = 600
  default_instance_warmup   = 600

  launch_template {
    id      = aws_launch_template.video_worker[0].id
    version = tostring(aws_launch_template.video_worker[0].latest_version)
  }

  dynamic "tag" {
    for_each = { Name = local.video_worker_name, Project = var.project_name, ManagedBy = "Terraform" }
    content {
      key                 = tag.key
      value               = tag.value
      propagate_at_launch = true
    }
  }

  lifecycle {
    # As políticas de escala alteram esse valor; um apply comum não deve desfazer a escala.
    ignore_changes = [desired_capacity]
  }
}

resource "aws_autoscaling_policy" "video_worker_scale_out" {
  count = var.enable_video_processing ? 1 : 0

  name                      = "${local.video_worker_name}-add"
  autoscaling_group_name    = aws_autoscaling_group.video_worker[0].name
  policy_type               = "StepScaling"
  adjustment_type           = "ChangeInCapacity"
  estimated_instance_warmup = 600

  step_adjustment {
    metric_interval_lower_bound = 0
    scaling_adjustment          = 1
  }
}

resource "aws_autoscaling_policy" "video_worker_scale_in" {
  count = var.enable_video_processing ? 1 : 0

  name                   = "${local.video_worker_name}-remove"
  autoscaling_group_name = aws_autoscaling_group.video_worker[0].name
  policy_type            = "StepScaling"
  adjustment_type        = "ChangeInCapacity"

  step_adjustment {
    metric_interval_upper_bound = 0
    scaling_adjustment          = -1
  }
}

# Vídeos esperando na fila: adiciona um worker por minuto até o máximo.
resource "aws_cloudwatch_metric_alarm" "video_backlog" {
  count = var.enable_video_processing ? 1 : 0

  alarm_name          = "${var.project_name}-video-backlog"
  alarm_description   = "Add one video worker while videos wait in the queue"
  namespace           = "AWS/SQS"
  metric_name         = local.video_queue_metrics.visible
  statistic           = "Maximum"
  comparison_operator = "GreaterThanOrEqualToThreshold"
  threshold           = 1
  period              = 60
  evaluation_periods  = 1
  treat_missing_data  = "notBreaching"
  dimensions          = { QueueName = aws_sqs_queue.video_jobs[0].name }
  alarm_actions       = [aws_autoscaling_policy.video_worker_scale_out[0].arn]
}

# Fila vazia e nada em processamento por 15 minutos: remove um worker.
resource "aws_cloudwatch_metric_alarm" "video_idle" {
  count = var.enable_video_processing ? 1 : 0

  alarm_name          = "${var.project_name}-video-idle"
  alarm_description   = "Remove one video worker after 15 minutes without queued or in-flight videos"
  comparison_operator = "LessThanOrEqualToThreshold"
  threshold           = 0
  evaluation_periods  = 15
  datapoints_to_alarm = 15
  treat_missing_data  = "breaching"
  alarm_actions       = [aws_autoscaling_policy.video_worker_scale_in[0].arn]

  metric_query {
    id          = "pending"
    expression  = "visible + in_flight"
    label       = "Videos queued or in processing"
    return_data = true
  }

  dynamic "metric_query" {
    for_each = local.video_queue_metrics
    content {
      id = metric_query.key
      metric {
        namespace   = "AWS/SQS"
        metric_name = metric_query.value
        period      = 60
        stat        = "Maximum"
        dimensions  = { QueueName = aws_sqs_queue.video_jobs[0].name }
      }
    }
  }
}

# Vídeo que falhou três vezes: avisa pelo SNS da equipe, quando configurado.
resource "aws_cloudwatch_metric_alarm" "video_dlq" {
  count = var.enable_video_processing ? 1 : 0

  alarm_name          = "${var.project_name}-video-dlq"
  alarm_description   = "Videos failed three times and moved to the dead-letter queue"
  namespace           = "AWS/SQS"
  metric_name         = local.video_queue_metrics.visible
  statistic           = "Maximum"
  comparison_operator = "GreaterThanOrEqualToThreshold"
  threshold           = 1
  period              = 60
  evaluation_periods  = 1
  treat_missing_data  = "notBreaching"
  dimensions          = { QueueName = aws_sqs_queue.video_jobs_dlq[0].name }
  alarm_actions       = local.alarm_notification_actions
  ok_actions          = local.alarm_notification_actions
}
