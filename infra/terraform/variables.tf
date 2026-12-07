variable "aws_region" {
  description = "Região permitida na conta AWS do projeto."
  type        = string
  default     = "us-east-1"
  nullable    = false
}

variable "project_name" {
  description = "Prefixo dos nomes e tag Project dos recursos."
  type        = string
  default     = "tes"
  nullable    = false

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{2,31}$", var.project_name))
    error_message = "Use de 3 a 32 caracteres: letras minúsculas, números e hífen, começando com uma letra."
  }
}

variable "availability_zone" {
  description = "Zona da sub-rede; null permite que a AWS selecione uma na região."
  type        = string
  default     = null
}

variable "secondary_availability_zone" {
  description = "Zona da segunda sub-rede pública, na região escolhida e diferente da primeira zona."
  type        = string
  default     = "us-east-1b"
  nullable    = false
}

variable "admin_ipv4_cidr" {
  description = "IPv4 público administrativo com /32 para SSH; null mantém SSH fechado."
  type        = string
  default     = null

  validation {
    condition = var.admin_ipv4_cidr == null ? true : (
      can(cidrnetmask(var.admin_ipv4_cidr)) &&
      can(regex("/32$", var.admin_ipv4_cidr))
    )
    error_message = "Informe um IPv4 válido com /32 ou null. SSH para redes amplas não é permitido."
  }
}

variable "enable_alb" {
  description = "Provisiona o ALB HTTPS e seus alarmes após configurar domínio, certificado e EC2."
  type        = bool
  default     = false
  nullable    = false
}

variable "alb_domain_name" {
  description = "Domínio público configurável no DNS, coberto pelo certificado do ALB."
  type        = string
  default     = null

  validation {
    condition = var.alb_domain_name == null ? true : (
      length(var.alb_domain_name) <= 253 &&
      can(regex("^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\\.)+[a-z]{2,63}$", var.alb_domain_name))
    )
    error_message = "Informe um domínio em minúsculas, sem protocolo, porta, caminho ou curingas."
  }
}

variable "alb_certificate_arn" {
  description = "ARN de certificado ACM válido para o domínio, na mesma região do ALB."
  type        = string
  default     = null

  validation {
    condition = var.alb_certificate_arn == null ? true : can(regex(
      "^arn:[a-z0-9-]+:acm:[a-z0-9-]+:[0-9]{12}:certificate/[0-9a-f-]{36}$",
      var.alb_certificate_arn,
    ))
    error_message = "Informe um ARN de certificado do ACM ou null."
  }
}

variable "alb_target_instance_id" {
  description = "EC2 existente a registrar no ALB; a instância não será gerenciada por este Terraform."
  type        = string
  default     = null

  validation {
    condition = var.alb_target_instance_id == null ? true : can(regex(
      "^i-([0-9a-f]{8}|[0-9a-f]{17})$", var.alb_target_instance_id,
    ))
    error_message = "Informe um ID de instância EC2 válido ou null."
  }
}

variable "restrict_ec2_to_alb" {
  description = "Remove HTTP/HTTPS públicos da EC2 após validar o acesso pelo ALB e migrar o DNS."
  type        = bool
  default     = false
  nullable    = false
}

variable "alb_5xx_alarm_threshold" {
  description = "Quantidade mínima de erros 5xx por minuto em dois períodos consecutivos para gerar alarme."
  type        = number
  default     = 5
  nullable    = false

  validation {
    condition     = var.alb_5xx_alarm_threshold >= 1 && floor(var.alb_5xx_alarm_threshold) == var.alb_5xx_alarm_threshold
    error_message = "O limiar de erros deve ser um inteiro positivo."
  }
}

variable "alb_alarm_action_arns" {
  description = "ARNs de ações existentes para alarmes e recuperação; vazio mantém os estados apenas no CloudWatch."
  type        = list(string)
  default     = []
  nullable    = false
}

variable "alarm_notification_email" {
  description = "E-mail para alertas e recuperação dos alarmes do projeto com ALB ativo; null desativa o SNS. Exige confirmação por e-mail."
  type        = string
  default     = null

  validation {
    condition     = var.alarm_notification_email == null ? true : can(regex("^[^[:space:]@]+@[^[:space:]@]+\\.[^[:space:]@]+$", var.alarm_notification_email))
    error_message = "Informe um endereço de e-mail válido, sem espaços, ou null."
  }
}
