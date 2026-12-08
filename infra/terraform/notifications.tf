locals {
  alarm_notification_actions = aws_sns_topic.alarm_notifications[*].arn
}

resource "aws_sns_topic" "alarm_notifications" {
  count = var.enable_alb && var.alarm_notification_email != null ? 1 : 0

  name = "${var.project_name}-alarm-notifications"
}

resource "aws_sns_topic_policy" "alarm_notifications" {
  count = length(aws_sns_topic.alarm_notifications)

  arn = aws_sns_topic.alarm_notifications[0].arn
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "OwnerAccess"
        Effect    = "Allow"
        Principal = { AWS = "arn:${split(":", aws_sns_topic.alarm_notifications[0].arn)[1]}:iam::${split(":", aws_sns_topic.alarm_notifications[0].arn)[4]}:root" }
        Action = [
          "SNS:GetTopicAttributes",
          "SNS:SetTopicAttributes",
          "SNS:AddPermission",
          "SNS:RemovePermission",
          "SNS:DeleteTopic",
          "SNS:Subscribe",
          "SNS:ListSubscriptionsByTopic",
          "SNS:Publish",
        ]
        Resource = aws_sns_topic.alarm_notifications[0].arn
      },
      {
        Sid       = "ProjectCloudWatchAlarms"
        Effect    = "Allow"
        Principal = { Service = "cloudwatch.amazonaws.com" }
        Action    = "sns:Publish"
        Resource  = aws_sns_topic.alarm_notifications[0].arn
        Condition = {
          StringEquals = { "aws:SourceAccount" = split(":", aws_sns_topic.alarm_notifications[0].arn)[4] }
          ArnLike = {
            "aws:SourceArn" = "arn:${split(":", aws_sns_topic.alarm_notifications[0].arn)[1]}:cloudwatch:${var.aws_region}:${split(":", aws_sns_topic.alarm_notifications[0].arn)[4]}:alarm:${var.project_name}-*"
          }
        }
      },
    ]
  })
}

resource "aws_sns_topic_subscription" "alarm_email" {
  count = length(aws_sns_topic.alarm_notifications)

  topic_arn = aws_sns_topic.alarm_notifications[0].arn
  protocol  = "email"
  endpoint  = var.alarm_notification_email

  depends_on = [aws_sns_topic_policy.alarm_notifications]
}
