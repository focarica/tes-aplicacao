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

variable "video_worker_ami_id" {
  description = "AMI x86_64 dos workers; null usa o Ubuntu 24.04 mais recente da Canonical."
  type        = string
  default     = null

  validation {
    condition     = var.video_worker_ami_id == null ? true : can(regex("^ami-([0-9a-f]{8}|[0-9a-f]{17})$", var.video_worker_ami_id))
    error_message = "Informe o ID de uma AMI ou null."
  }
}

variable "video_worker_instance_type" {
  description = "Tipo das EC2 dos workers; a conversão usa CPU, então tipos maiores reduzem o tempo por vídeo."
  type        = string
  default     = "t3.small"
  nullable    = false

  validation {
    condition     = contains(["t3.small", "t3.medium", "c5.large"], var.video_worker_instance_type)
    error_message = "Use t3.small, t3.medium ou c5.large; revise o custo antes de trocar."
  }
}

variable "video_worker_max_instances" {
  description = "Máximo de workers; o mínimo é zero, para não haver custo com a fila vazia."
  type        = number
  default     = 2
  nullable    = false

  validation {
    condition     = var.video_worker_max_instances >= 1 && var.video_worker_max_instances <= 4 && var.video_worker_max_instances == floor(var.video_worker_max_instances)
    error_message = "Use um número inteiro de 1 a 4."
  }
}

variable "video_worker_repository_url" {
  description = "Repositório Git público clonado pelos workers no boot."
  type        = string
  default     = "https://github.com/focarica/tes-aplicacao.git"
  nullable    = false

  validation {
    condition     = can(regex("^https://[^\\s'\"]+\\.git$", var.video_worker_repository_url))
    error_message = "Informe a URL HTTPS do repositório, terminada em .git."
  }
}

variable "video_worker_repository_ref" {
  description = "Branch ou tag com o código do worker."
  type        = string
  default     = "main"
  nullable    = false

  validation {
    condition     = can(regex("^[A-Za-z0-9._/-]{1,100}$", var.video_worker_repository_ref))
    error_message = "Use o nome de uma branch ou tag."
  }
}

variable "video_worker_database_url_parameter" {
  description = "Parâmetro SecureString do SSM, criado fora do Terraform, com a DATABASE_URL do RDS."
  type        = string
  default     = "/tes/video-worker/database-url"
  nullable    = false

  validation {
    condition     = can(regex("^/[A-Za-z0-9_.-]+(/[A-Za-z0-9_.-]+)*$", var.video_worker_database_url_parameter))
    error_message = "Informe o nome completo do parâmetro, começando com /."
  }
}

variable "video_renditions" {
  description = "Qualidades geradas pelos workers, pelo lado menor do vídeo."
  type        = string
  default     = "720,480"
  nullable    = false

  validation {
    condition     = can(regex("^[0-9]{3,4}(,[0-9]{3,4})*$", var.video_renditions))
    error_message = "Use alturas separadas por vírgula, como 720,480."
  }
}

variable "video_worker_node_version" {
  description = "Versão do Node.js 22 instalada nos workers, verificada pelo SHASUMS256 oficial."
  type        = string
  default     = "22.23.1"
  nullable    = false

  validation {
    condition     = can(regex("^22\\.[0-9]+\\.[0-9]+$", var.video_worker_node_version))
    error_message = "Use uma versão 22.x.y do Node.js."
  }
}
