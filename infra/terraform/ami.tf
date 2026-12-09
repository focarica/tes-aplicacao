resource "aws_ami_from_instance" "application" {
  count = var.create_application_ami ? 1 : 0

  name                    = coalesce(var.application_ami_name, "${var.project_name}-app")
  description             = "Application image captured from the existing EC2"
  source_instance_id      = var.alb_target_instance_id
  snapshot_without_reboot = false
  tags                    = { Name = coalesce(var.application_ami_name, "${var.project_name}-app") }

  lifecycle {
    create_before_destroy = true

    precondition {
      condition     = var.alb_target_instance_id != null
      error_message = "Informe alb_target_instance_id com a EC2 preparada antes de capturar a AMI. A captura reinicia essa instância."
    }
  }
}
