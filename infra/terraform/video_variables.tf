variable "enable_video_processing" {
  description = "Cria a fila de vídeos, a DLQ, a notificação do bucket e o Auto Scaling dos workers. Desligado por padrão."
  type        = bool
  default     = false
  nullable    = false
}

variable "media_bucket_name" {
  description = "Bucket existente da galeria; a notificação substitui as notificações já configuradas nele."
  type        = string
  default     = "tes-app-es2"
  nullable    = false

  validation {
    condition     = can(regex("^[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]$", var.media_bucket_name))
    error_message = "Informe o nome do bucket, sem ARN nem s3://."
  }
}
