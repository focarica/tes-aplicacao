# Provedor simulado: nenhuma fila, papel ou EC2 é criado na AWS.
mock_provider "aws" {
  mock_resource "aws_sqs_queue" {
    defaults = {
      arn  = "arn:aws:sqs:us-east-1:123456789012:tes-testes-video-jobs"
      url  = "https://sqs.us-east-1.amazonaws.com/123456789012/tes-testes-video-jobs"
      id   = "https://sqs.us-east-1.amazonaws.com/123456789012/tes-testes-video-jobs"
      name = "tes-testes-video-jobs"
    }
  }
  mock_resource "aws_iam_role" {
    defaults = { arn = "arn:aws:iam::123456789012:role/tes-testes-video-worker-role", name = "tes-testes-video-worker-role", id = "tes-testes-video-worker-role" }
  }
  mock_resource "aws_iam_instance_profile" {
    defaults = { arn = "arn:aws:iam::123456789012:instance-profile/tes-testes-video-worker-profile", name = "tes-testes-video-worker-profile" }
  }
  mock_resource "aws_launch_template" {
    defaults = { id = "lt-0123456789abcdef0", latest_version = 1 }
  }
  mock_resource "aws_autoscaling_group" {
    defaults = { name = "tes-testes-video-worker-asg" }
  }
  mock_resource "aws_autoscaling_policy" {
    defaults = { arn = "arn:aws:autoscaling:us-east-1:123456789012:scalingPolicy:00000000-0000-0000-0000-000000000000:autoScalingGroupName/tes-testes-video-worker-asg:policyName/video" }
  }
  mock_data "aws_caller_identity" {
    defaults = { account_id = "123456789012" }
  }
  mock_data "aws_ami" {
    defaults = { id = "ami-0123456789abcdef0", architecture = "x86_64", root_device_type = "ebs", root_device_name = "/dev/sda1", state = "available" }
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

variables {
  aws_region                     = "us-east-1"
  project_name                   = "tes-testes"
  availability_zone              = "us-east-1a"
  secondary_availability_zone    = "us-east-1b"
  enable_alb                     = false
  enable_waf                     = false
  enable_autoscaling             = false
  register_existing_instance     = false
  autoscaling_use_public_subnets = true
  enable_video_processing        = true
  media_bucket_name              = "tes-app-es2"
}

run "desligado_nao_cria_recursos_de_video" {
  command = apply

  variables {
    enable_video_processing = false
  }

  assert {
    condition = (
      length(aws_sqs_queue.video_jobs) == 0 &&
      length(aws_sqs_queue.video_jobs_dlq) == 0 &&
      length(aws_s3_bucket_notification.video_uploads) == 0 &&
      length(aws_iam_role.video_worker) == 0 &&
      length(aws_autoscaling_group.video_worker) == 0 &&
      length(aws_cloudwatch_metric_alarm.video_backlog) == 0
    )
    error_message = "Com a chave desligada, nenhum recurso de vídeo deve ser criado."
  }
}

run "fila_com_dlq_e_notificacao_restrita_ao_bucket" {
  command = apply

  assert {
    condition = (
      aws_sqs_queue.video_jobs[0].visibility_timeout_seconds == 1800 &&
      aws_sqs_queue.video_jobs[0].receive_wait_time_seconds == 20 &&
      aws_sqs_queue.video_jobs[0].sqs_managed_sse_enabled &&
      jsondecode(aws_sqs_queue.video_jobs[0].redrive_policy).maxReceiveCount == 3 &&
      jsondecode(aws_sqs_queue.video_jobs[0].redrive_policy).deadLetterTargetArn == aws_sqs_queue.video_jobs_dlq[0].arn
    )
    error_message = "A fila deve ter visibilidade de 30 minutos, long polling, criptografia e DLQ após 3 tentativas."
  }

  assert {
    condition = (
      one(aws_s3_bucket_notification.video_uploads[0].queue).filter_prefix == "uploads/" &&
      toset(one(aws_s3_bucket_notification.video_uploads[0].queue).events) == toset(["s3:ObjectCreated:Put", "s3:ObjectCreated:CompleteMultipartUpload"])
    )
    error_message = "Só uploads novos em uploads/ devem gerar mensagens; cópias de renomeação ficam de fora."
  }

  assert {
    condition = (
      jsondecode(aws_sqs_queue_policy.video_jobs[0].policy).Statement[0].Principal.Service == "s3.amazonaws.com" &&
      jsondecode(aws_sqs_queue_policy.video_jobs[0].policy).Statement[0].Condition.ArnEquals["aws:SourceArn"] == "arn:aws:s3:::tes-app-es2" &&
      jsondecode(aws_sqs_queue_policy.video_jobs[0].policy).Statement[0].Condition.StringEquals["aws:SourceAccount"] == "123456789012"
    )
    error_message = "A fila só deve aceitar mensagens do bucket da galeria, na mesma conta."
  }
}

run "worker_com_permissoes_minimas_e_sem_segredos_no_user_data" {
  command = apply

  assert {
    condition = (
      toset(flatten([for statement in jsondecode(aws_iam_role_policy.video_worker[0].policy).Statement : statement.Action])) == toset([
        "sqs:ReceiveMessage", "sqs:DeleteMessage", "sqs:ChangeMessageVisibility", "sqs:GetQueueAttributes",
        "s3:GetObject", "s3:PutObject", "ssm:GetParameter",
      ]) &&
      toset([for statement in jsondecode(aws_iam_role_policy.video_worker[0].policy).Statement : statement.Resource]) == toset([
        aws_sqs_queue.video_jobs[0].arn,
        "arn:aws:s3:::tes-app-es2/uploads/*",
        "arn:aws:s3:::tes-app-es2/processed/*",
        "arn:aws:ssm:us-east-1:123456789012:parameter/tes/video-worker/database-url",
      ])
    )
    error_message = "O worker deve ler a fila e os originais, gravar só em processed/ e ler só o parâmetro da DATABASE_URL."
  }

  assert {
    condition = (
      aws_autoscaling_group.video_worker[0].min_size == 0 &&
      aws_autoscaling_group.video_worker[0].max_size == 2 &&
      aws_launch_template.video_worker[0].metadata_options[0].http_tokens == "required" &&
      aws_launch_template.video_worker[0].image_id == "ami-0123456789abcdef0"
    )
    error_message = "Os workers devem escalar de 0 a 2, exigir IMDSv2 e usar o Ubuntu quando nenhuma AMI for informada."
  }

  assert {
    condition = (
      strcontains(base64decode(aws_launch_template.video_worker[0].user_data), "--conditions=react-server dist/worker.cjs") &&
      strcontains(base64decode(aws_launch_template.video_worker[0].user_data), "--name '/tes/video-worker/database-url'") &&
      !strcontains(base64decode(aws_launch_template.video_worker[0].user_data), "postgresql://")
    )
    error_message = "O user data deve iniciar o worker e ler a DATABASE_URL do SSM, sem conter a conexão."
  }
}

run "escala_pela_fila_e_alerta_da_dlq" {
  command = apply

  assert {
    condition = (
      aws_cloudwatch_metric_alarm.video_backlog[0].metric_name == "ApproximateNumberOfMessagesVisible" &&
      aws_cloudwatch_metric_alarm.video_backlog[0].dimensions.QueueName == aws_sqs_queue.video_jobs[0].name &&
      aws_cloudwatch_metric_alarm.video_backlog[0].alarm_actions == toset([aws_autoscaling_policy.video_worker_scale_out[0].arn]) &&
      one(aws_autoscaling_policy.video_worker_scale_out[0].step_adjustment).scaling_adjustment == 1
    )
    error_message = "Vídeos na fila devem adicionar um worker."
  }

  assert {
    condition = (
      aws_cloudwatch_metric_alarm.video_idle[0].evaluation_periods == 15 &&
      aws_cloudwatch_metric_alarm.video_idle[0].threshold == 0 &&
      length(aws_cloudwatch_metric_alarm.video_idle[0].metric_query) == 3 &&
      aws_cloudwatch_metric_alarm.video_idle[0].alarm_actions == toset([aws_autoscaling_policy.video_worker_scale_in[0].arn]) &&
      one(aws_autoscaling_policy.video_worker_scale_in[0].step_adjustment).scaling_adjustment == -1
    )
    error_message = "Só a fila vazia e sem vídeos em processamento por 15 minutos deve remover um worker."
  }

  assert {
    condition     = aws_cloudwatch_metric_alarm.video_dlq[0].metric_name == "ApproximateNumberOfMessagesVisible"
    error_message = "Mensagens na DLQ devem gerar alarme."
  }
}

run "recusar_workers_sem_sub_redes" {
  command = plan

  variables {
    autoscaling_use_public_subnets = false
    autoscaling_private_subnet_ids = []
  }

  expect_failures = [aws_launch_template.video_worker]
}
