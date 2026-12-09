# Provedor simulado: nenhuma fila é criada na AWS.
mock_provider "aws" {
  mock_resource "aws_sqs_queue" {
    defaults = {
      arn  = "arn:aws:sqs:us-east-1:123456789012:tes-testes-video-jobs"
      url  = "https://sqs.us-east-1.amazonaws.com/123456789012/tes-testes-video-jobs"
      id   = "https://sqs.us-east-1.amazonaws.com/123456789012/tes-testes-video-jobs"
      name = "tes-testes-video-jobs"
    }
  }
  mock_data "aws_caller_identity" {
    defaults = { account_id = "123456789012" }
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
      length(aws_s3_bucket_notification.video_uploads) == 0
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
