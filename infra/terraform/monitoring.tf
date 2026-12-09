locals {
  alb_alarm_definitions = {
    no_healthy_targets = {
      metric_name         = "HealthyHostCount"
      statistic           = "Maximum"
      comparison_operator = "LessThanThreshold"
      threshold           = 1
      treat_missing_data  = "breaching"
      target_group        = true
      description         = "No healthy application target, or missing health metrics, for two minutes"
    }
    unhealthy_targets = {
      metric_name         = "UnHealthyHostCount"
      statistic           = "Minimum"
      comparison_operator = "GreaterThanOrEqualToThreshold"
      threshold           = 1
      treat_missing_data  = "missing"
      target_group        = true
      description         = "At least one target unhealthy across ALB nodes for two minutes"
    }
    alb_5xx = {
      metric_name         = "HTTPCode_ELB_5XX_Count"
      statistic           = "Sum"
      comparison_operator = "GreaterThanOrEqualToThreshold"
      threshold           = var.alb_5xx_alarm_threshold
      treat_missing_data  = "notBreaching"
      target_group        = false
      description         = "ALB-generated 5xx responses above the configured threshold for two minutes"
    }
    application_5xx = {
      metric_name         = "HTTPCode_Target_5XX_Count"
      statistic           = "Sum"
      comparison_operator = "GreaterThanOrEqualToThreshold"
      threshold           = var.alb_5xx_alarm_threshold
      treat_missing_data  = "notBreaching"
      target_group        = true
      description         = "Application-generated 5xx responses above the configured threshold for two minutes"
    }
  }
}

resource "aws_cloudwatch_metric_alarm" "alb" {
  for_each = var.enable_alb ? local.alb_alarm_definitions : {}

  alarm_name          = "${var.project_name}-${each.key}"
  alarm_description   = each.value.description
  namespace           = "AWS/ApplicationELB"
  metric_name         = each.value.metric_name
  statistic           = each.value.statistic
  comparison_operator = each.value.comparison_operator
  threshold           = each.value.threshold
  period              = 60
  evaluation_periods  = 2
  datapoints_to_alarm = 2
  treat_missing_data  = each.value.treat_missing_data
  alarm_actions       = distinct(concat(var.alb_alarm_action_arns, local.alarm_notification_actions))
  ok_actions          = distinct(concat(var.alb_alarm_action_arns, local.alarm_notification_actions))

  dimensions = merge(
    { LoadBalancer = aws_lb.web[0].arn_suffix },
    each.value.target_group ? { TargetGroup = aws_lb_target_group.web[0].arn_suffix } : {},
  )
}
