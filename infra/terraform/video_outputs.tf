output "video_queue_url" {
  description = "Fila SQS dos vídeos; configurar em VIDEO_QUEUE_URL para rodar o worker fora do ASG."
  value       = try(aws_sqs_queue.video_jobs[0].url, null)
}

output "video_dlq_url" {
  description = "Fila com os vídeos que falharam três vezes."
  value       = try(aws_sqs_queue.video_jobs_dlq[0].url, null)
}

output "video_worker_security_group_id" {
  description = "Security Group dos workers; liberar a porta 5432 a partir dele no Security Group do RDS."
  value       = try(aws_security_group.video_worker[0].id, null)
}

output "video_worker_role_name" {
  description = "IAM Role dos workers, com permissões mínimas."
  value       = try(aws_iam_role.video_worker[0].name, null)
}

output "video_worker_autoscaling_group_name" {
  description = "Auto Scaling Group dos workers, que escala pelo tamanho da fila."
  value       = try(aws_autoscaling_group.video_worker[0].name, null)
}
