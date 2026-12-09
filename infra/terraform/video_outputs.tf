output "video_queue_url" {
  description = "Fila SQS dos vídeos; configurar em VIDEO_QUEUE_URL para rodar o worker fora do ASG."
  value       = try(aws_sqs_queue.video_jobs[0].url, null)
}

output "video_dlq_url" {
  description = "Fila com os vídeos que falharam três vezes."
  value       = try(aws_sqs_queue.video_jobs_dlq[0].url, null)
}
