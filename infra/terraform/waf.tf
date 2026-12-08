locals {
  waf_managed_rule_groups = {
    common = {
      name     = "AWSManagedRulesCommonRuleSet"
      priority = 10
    }
    known_bad_inputs = {
      name     = "AWSManagedRulesKnownBadInputsRuleSet"
      priority = 20
    }
  }
}

resource "aws_wafv2_web_acl" "web" {
  count = var.enable_waf ? 1 : 0

  name        = "${var.project_name}-web-acl"
  description = "Application request filtering. Start in count mode before enforcing rules"
  scope       = "REGIONAL"

  default_action {
    allow {}
  }

  rule {
    name     = "rate_limit"
    priority = 0

    action {
      dynamic "count" {
        for_each = var.waf_mode == "count" ? [1] : []
        content {}
      }

      dynamic "block" {
        for_each = var.waf_mode == "block" ? [1] : []
        content {
          custom_response {
            response_code = 429
          }
        }
      }
    }

    statement {
      rate_based_statement {
        aggregate_key_type    = "IP"
        evaluation_window_sec = 300
        limit                 = var.waf_rate_limit
      }
    }

    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "${var.project_name}-rate-limit"
      sampled_requests_enabled   = false
    }
  }

  dynamic "rule" {
    for_each = local.waf_managed_rule_groups

    content {
      name     = rule.key
      priority = rule.value.priority

      override_action {
        dynamic "count" {
          for_each = var.waf_mode == "count" ? [1] : []
          content {}
        }

        dynamic "none" {
          for_each = var.waf_mode == "block" ? [1] : []
          content {}
        }
      }

      statement {
        managed_rule_group_statement {
          name        = rule.value.name
          vendor_name = "AWS"
        }
      }

      visibility_config {
        cloudwatch_metrics_enabled = true
        metric_name                = "${var.project_name}-${rule.key}"
        sampled_requests_enabled   = false
      }
    }
  }

  visibility_config {
    cloudwatch_metrics_enabled = true
    metric_name                = "${var.project_name}-web-acl"
    sampled_requests_enabled   = false
  }

  lifecycle {
    precondition {
      condition     = var.enable_alb
      error_message = "Ative e configure o ALB antes de habilitar o WAF regional."
    }
  }
}

resource "aws_wafv2_web_acl_association" "alb" {
  count = var.enable_waf && var.enable_alb ? 1 : 0

  resource_arn = aws_lb.web[0].arn
  web_acl_arn  = aws_wafv2_web_acl.web[0].arn
}
