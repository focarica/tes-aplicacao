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
  description = "EC2 de origem da AMI e destino manual do ALB enquanto register_existing_instance estiver ativo."
  type        = string
  default     = null

  validation {
    condition = var.alb_target_instance_id == null ? true : can(regex(
      "^i-([0-9a-f]{8}|[0-9a-f]{17})$", var.alb_target_instance_id,
    ))
    error_message = "Informe um ID de instância EC2 válido ou null."
  }
}

variable "register_existing_instance" {
  description = "Mantém o registro manual da EC2 no ALB. Após adoção pelo ASG, remova o attachment do estado sem desregistrar antes de desativar."
  type        = bool
  default     = true
  nullable    = false
}

variable "alb_health_check_path" {
  description = "Caminho que responde 200 sem sessão; /login pode ser usado temporariamente até publicar /api/health."
  type        = string
  default     = "/api/health"
  nullable    = false

  validation {
    condition     = length(var.alb_health_check_path) <= 1024 && can(regex("^/[^[:space:]?#]*$", var.alb_health_check_path))
    error_message = "Informe um caminho iniciado por /, com até 1024 caracteres, sem URL completa, espaços, query ou fragmento."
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




variable "create_application_ami" {
  description = "Captura uma AMI da EC2 existente; reinicia a origem e cria snapshots cobrados. Independente de ativar o ASG."
  type        = bool
  default     = false
  nullable    = false
}

variable "application_ami_name" {
  description = "Nome único da versão da AMI; null usa o prefixo do projeto seguido de -app."
  type        = string
  default     = null

  validation {
    condition     = var.application_ami_name == null ? true : can(regex("^[A-Za-z0-9][A-Za-z0-9._-]{2,126}$", var.application_ami_name))
    error_message = "Use um nome de versão com 3 a 127 caracteres: letras, números, ponto, hífen ou sublinhado."
  }
}

variable "enable_autoscaling" {
  description = "Cria Launch Template, ASG e escala por CPU/RAM após preparar AMI, conectividade e IAM."
  type        = bool
  default     = false
  nullable    = false
}

variable "autoscaling_ami_id" {
  description = "AMI própria existente; null usa a imagem capturada por create_application_ami. Aplicação e nginx devem iniciar automaticamente."
  type        = string
  default     = null

  validation {
    condition     = var.autoscaling_ami_id == null ? true : can(regex("^ami-([0-9a-f]{8}|[0-9a-f]{17})$", var.autoscaling_ami_id))
    error_message = "Informe o ID de uma AMI da aplicação ou null; a imagem Ubuntu original não contém o deploy."
  }
}

variable "autoscaling_private_subnet_ids" {
  description = "Duas sub-redes privadas existentes; rede e saída para serviços AWS são preparadas separadamente."
  type        = list(string)
  default     = []
  nullable    = false

  validation {
    condition = (
      length(var.autoscaling_private_subnet_ids) == 0 || (
        length(var.autoscaling_private_subnet_ids) == 2 &&
        length(toset(var.autoscaling_private_subnet_ids)) == 2 &&
        alltrue([for id in var.autoscaling_private_subnet_ids : can(regex("^subnet-([0-9a-f]{8}|[0-9a-f]{17})$", id))])
      )
    )
    error_message = "Informe dois IDs de sub-redes diferentes ou deixe a lista vazia enquanto desativado."
  }
}

variable "autoscaling_use_public_subnets" {
  description = "Usa as duas sub-redes públicas existentes e IP público nas novas EC2; entrada HTTPS continua restrita ao SG do ALB."
  type        = bool
  default     = false
  nullable    = false
}

variable "autoscaling_adoption_mode" {
  description = "Cria o grupo vazio para anexar a EC2 atual, com lançamento, término e ações de escala suspensos até concluir a adoção."
  type        = bool
  default     = false
  nullable    = false
}

variable "autoscaling_instance_type" {
  description = "Tipo x86_64 das novas EC2; o padrão mantém t3.small."
  type        = string
  default     = "t3.small"
  nullable    = false

  validation {
    condition     = contains(["t3.micro", "t3.small", "t3.medium"], var.autoscaling_instance_type)
    error_message = "Use t3.micro, t3.small ou t3.medium; revise capacidade e custos antes de ativar."
  }
}

variable "autoscaling_instance_profile_name" {
  description = "Perfil IAM existente com permissões da aplicação e de métricas; este código não altera a Role compartilhada."
  type        = string
  default     = "ec2-app-role"
  nullable    = false

  validation {
    condition     = can(regex("^[A-Za-z0-9_+=,.@-]{1,128}$", var.autoscaling_instance_profile_name))
    error_message = "Informe o nome do perfil IAM existente, sem ARN ou caminho."
  }
}

variable "autoscaling_capacity" {
  description = "Capacidade final do ASG, incluindo a EC2 adotada. O modo de adoção inicia mínimo e desejado em zero."
  type        = object({ min = number, desired = number, max = number })
  default     = { min = 1, desired = 1, max = 2 }
  nullable    = false

  validation {
    condition = (
      var.autoscaling_capacity.min >= 1 &&
      var.autoscaling_capacity.desired >= var.autoscaling_capacity.min &&
      var.autoscaling_capacity.max >= var.autoscaling_capacity.desired &&
      var.autoscaling_capacity.max > var.autoscaling_capacity.min &&
      alltrue([for capacity in values(var.autoscaling_capacity) : capacity == floor(capacity)])
    )
    error_message = "Use capacidades inteiras com 1 <= min <= desired <= max e max > min."
  }
}

variable "autoscaling_boot_seconds" {
  description = "Carência dos health checks e warmup; medir o tempo real de inicialização antes de ajustar."
  type        = number
  default     = 300
  nullable    = false

  validation {
    condition     = var.autoscaling_boot_seconds >= 60 && var.autoscaling_boot_seconds <= 3600 && floor(var.autoscaling_boot_seconds) == var.autoscaling_boot_seconds
    error_message = "Informe um tempo inteiro entre 60 e 3600 segundos."
  }
}

variable "enable_waf" {
  description = "Cria uma Web ACL regional e a associa ao ALB; exige enable_alb."
  type        = bool
  default     = false
  nullable    = false
}

variable "waf_mode" {
  description = "count observa as regras; block aplica as ações de bloqueio após validação."
  type        = string
  default     = "count"
  nullable    = false

  validation {
    condition     = contains(["count", "block"], var.waf_mode)
    error_message = "Use count para observar ou block para aplicar os bloqueios."
  }
}

variable "waf_rate_limit" {
  description = "Limiar aproximado de requisições por IP em uma janela de 300 segundos; ajustar após observar tráfego legítimo."
  type        = number
  default     = 2000
  nullable    = false

  validation {
    condition     = var.waf_rate_limit >= 10 && var.waf_rate_limit <= 2000000000 && floor(var.waf_rate_limit) == var.waf_rate_limit
    error_message = "O limiar deve ser um inteiro entre 10 e 2000000000."
  }
}
