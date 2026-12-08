locals {
  alb_https_configured  = var.enable_alb && var.alb_certificate_arn != null && var.alb_domain_name != null
  alb_target_configured = var.enable_alb && var.register_existing_instance && var.alb_target_instance_id != null
}

data "aws_instance" "alb_target" {
  count       = local.alb_target_configured ? 1 : 0
  instance_id = var.alb_target_instance_id
}

resource "aws_security_group" "alb" {
  count       = var.enable_alb ? 1 : 0
  name        = "${var.project_name}-sg-alb"
  description = "Public HTTPS and HTTP redirect; outbound HTTPS to the application only"
  vpc_id      = aws_vpc.main.id

  tags = { Name = "${var.project_name}-sg-alb" }
}

resource "aws_vpc_security_group_ingress_rule" "alb" {
  for_each = var.enable_alb ? { http = 80, https = 443 } : {}

  security_group_id = aws_security_group.alb[0].id
  description       = each.key == "http" ? "HTTP redirect to HTTPS" : "HTTPS website"
  ip_protocol       = "tcp"
  from_port         = each.value
  to_port           = each.value
  cidr_ipv4         = "0.0.0.0/0"
}

resource "aws_vpc_security_group_egress_rule" "alb_to_web" {
  count = var.enable_alb ? 1 : 0

  security_group_id            = aws_security_group.alb[0].id
  referenced_security_group_id = aws_security_group.web.id
  description                  = "Application HTTPS and health checks"
  ip_protocol                  = "tcp"
  from_port                    = 443
  to_port                      = 443
}

resource "aws_vpc_security_group_ingress_rule" "web_from_alb" {
  count = var.enable_alb ? 1 : 0

  security_group_id            = aws_security_group.web.id
  referenced_security_group_id = aws_security_group.alb[0].id
  description                  = "HTTPS from ALB only"
  ip_protocol                  = "tcp"
  from_port                    = 443
  to_port                      = 443
}

resource "aws_lb" "web" {
  count = var.enable_alb ? 1 : 0

  name                       = "${substr(var.project_name, 0, 28)}-alb"
  internal                   = false
  load_balancer_type         = "application"
  ip_address_type            = "ipv4"
  security_groups            = [aws_security_group.alb[0].id]
  subnets                    = [aws_subnet.web.id, aws_subnet.web_secondary.id]
  drop_invalid_header_fields = true

  depends_on = [
    aws_route.internet,
    aws_route_table_association.web,
    aws_route_table_association.web_secondary,
  ]

  lifecycle {
    precondition {
      condition = (
        var.alb_domain_name != null && var.alb_certificate_arn != null &&
        (var.register_existing_instance ? var.alb_target_instance_id != null : var.enable_autoscaling)
      )
      error_message = "Configure domínio e certificado; registre a EC2 existente ou ative o ASG para fornecer destinos ao ALB."
    }

    precondition {
      condition     = var.alb_certificate_arn == null ? true : split(":", var.alb_certificate_arn)[3] == var.aws_region
      error_message = "O certificado ACM deve estar na mesma região do ALB."
    }

    precondition {
      condition = !local.alb_target_configured ? true : contains(
        [aws_subnet.web.id, aws_subnet.web_secondary.id], data.aws_instance.alb_target[0].subnet_id,
      )
      error_message = "A EC2 deve estar em uma das sub-redes públicas configuradas para o ALB."
    }

    precondition {
      condition = !local.alb_target_configured ? true : contains(
        data.aws_instance.alb_target[0].vpc_security_group_ids, aws_security_group.web.id,
      )
      error_message = "A EC2 deve usar o Security Group web gerenciado por este Terraform."
    }
  }
}

resource "aws_lb_target_group" "web" {
  count = var.enable_alb ? 1 : 0

  name        = "${substr(var.project_name, 0, 25)}-web-tg"
  port        = 443
  protocol    = "HTTPS"
  target_type = "instance"
  vpc_id      = aws_vpc.main.id

  health_check {
    enabled             = true
    protocol            = "HTTPS"
    port                = "traffic-port"
    path                = var.alb_health_check_path
    matcher             = "200"
    interval            = 30
    timeout             = 5
    healthy_threshold   = 2
    unhealthy_threshold = 2
  }
}

resource "aws_lb_target_group_attachment" "web" {
  count = local.alb_target_configured ? 1 : 0

  target_group_arn = aws_lb_target_group.web[0].arn
  target_id        = data.aws_instance.alb_target[0].id
  port             = 443
}

resource "aws_lb_listener" "http" {
  count = local.alb_https_configured ? 1 : 0

  load_balancer_arn = aws_lb.web[0].arn
  port              = 80
  protocol          = "HTTP"

  default_action {
    type = "redirect"

    redirect {
      host        = var.alb_domain_name
      port        = "443"
      protocol    = "HTTPS"
      status_code = "HTTP_301"
    }
  }
}

resource "aws_lb_listener" "https" {
  count = local.alb_https_configured ? 1 : 0

  load_balancer_arn = aws_lb.web[0].arn
  port              = 443
  protocol          = "HTTPS"
  ssl_policy        = "ELBSecurityPolicy-TLS13-1-2-Res-PQ-2025-09"
  certificate_arn   = var.alb_certificate_arn

  default_action {
    type = "fixed-response"

    fixed_response {
      content_type = "text/plain"
      message_body = "Not found"
      status_code  = "404"
    }
  }
}

resource "aws_lb_listener_rule" "health_not_public" {
  for_each = local.alb_https_configured ? {
    http  = aws_lb_listener.http[0].arn
    https = aws_lb_listener.https[0].arn
  } : {}

  listener_arn = each.value
  priority     = 1

  condition {
    path_pattern {
      values = ["/api/health", "/api/health/*"]
    }
  }

  action {
    type = "fixed-response"

    fixed_response {
      content_type = "text/plain"
      message_body = "Not found"
      status_code  = "404"
    }
  }
}

resource "aws_lb_listener_rule" "application" {
  count = local.alb_https_configured ? 1 : 0

  listener_arn = aws_lb_listener.https[0].arn
  priority     = 10

  condition {
    host_header {
      values = [var.alb_domain_name]
    }
  }

  action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.web[0].arn
  }
}
