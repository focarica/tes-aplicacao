locals {
  video_queue_name = "${var.project_name}-video-jobs"
  media_bucket_arn = "arn:aws:s3:::${var.media_bucket_name}"
}

data "aws_caller_identity" "video" {
  count = var.enable_video_processing ? 1 : 0
}

resource "aws_sqs_queue" "video_jobs_dlq" {
  count = var.enable_video_processing ? 1 : 0

  # Guarda as falhas por 14 dias, para análise.
  name                      = "${local.video_queue_name}-dlq"
  message_retention_seconds = 1209600
  sqs_managed_sse_enabled   = true
}

resource "aws_sqs_queue" "video_jobs" {
  count = var.enable_video_processing ? 1 : 0

  # O worker renova a visibilidade durante conversões longas; mensagens ficam até 4 dias.
  name                       = local.video_queue_name
  visibility_timeout_seconds = 1800
  message_retention_seconds  = 345600
  receive_wait_time_seconds  = 20
  sqs_managed_sse_enabled    = true

  redrive_policy = jsonencode({
    deadLetterTargetArn = aws_sqs_queue.video_jobs_dlq[0].arn
    maxReceiveCount     = 3
  })
}

resource "aws_sqs_queue_policy" "video_jobs" {
  count = var.enable_video_processing ? 1 : 0

  queue_url = aws_sqs_queue.video_jobs[0].id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "MediaBucketUploads"
        Effect    = "Allow"
        Principal = { Service = "s3.amazonaws.com" }
        Action    = "sqs:SendMessage"
        Resource  = aws_sqs_queue.video_jobs[0].arn
        Condition = {
          ArnEquals    = { "aws:SourceArn" = local.media_bucket_arn }
          StringEquals = { "aws:SourceAccount" = data.aws_caller_identity.video[0].account_id }
        }
      },
    ]
  })
}

# Substitui todas as notificações do bucket: confira as existentes antes de ativar.
resource "aws_s3_bucket_notification" "video_uploads" {
  count = var.enable_video_processing ? 1 : 0

  bucket = var.media_bucket_name

  queue {
    id            = "${var.project_name}-video-uploads"
    queue_arn     = aws_sqs_queue.video_jobs[0].arn
    events        = ["s3:ObjectCreated:Put", "s3:ObjectCreated:CompleteMultipartUpload"]
    filter_prefix = "uploads/"
  }

  depends_on = [aws_sqs_queue_policy.video_jobs]
}
