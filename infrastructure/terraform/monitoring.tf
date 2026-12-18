# Opt-in so existing portfolio deployments don't gain resources or alert costs.
variable "enable_pipeline_monitoring" {
  description = "Create CloudWatch dashboard, execution alarms, and Glue failure event logging."
  type        = bool
  default     = false
}

variable "pipeline_monitoring_alarm_actions" {
  description = "Optional SNS topic ARNs for CloudWatch alarm notifications. Empty means console-only."
  type        = list(string)
  default     = []
}

locals {
  monitored_sfn_metrics = toset(["ExecutionsFailed", "ExecutionsTimedOut", "ExecutionsAborted"])
}

resource "aws_cloudwatch_metric_alarm" "pipeline_execution" {
  for_each = var.enable_pipeline_monitoring ? local.monitored_sfn_metrics : toset([])

  alarm_name          = "${local.name}-${each.key}"
  alarm_description   = "Check the Step Functions execution history and the related Glue run."
  comparison_operator = "GreaterThanOrEqualToThreshold"
  evaluation_periods  = 1
  threshold           = 1
  metric_name         = each.key
  namespace           = "AWS/States"
  statistic           = "Sum"
  period              = 300
  treat_missing_data  = "notBreaching"
  alarm_actions       = var.pipeline_monitoring_alarm_actions
  dimensions          = { StateMachineArn = aws_sfn_state_machine.pipeline.arn }
}

resource "aws_cloudwatch_metric_alarm" "trigger_errors" {
  count = var.enable_pipeline_monitoring ? 1 : 0

  alarm_name          = "${local.name}-trigger-errors"
  alarm_description   = "Check the Lambda logs for Glue job submission errors."
  comparison_operator = "GreaterThanOrEqualToThreshold"
  evaluation_periods  = 1
  threshold           = 1
  metric_name         = "Errors"
  namespace           = "AWS/Lambda"
  statistic           = "Sum"
  period              = 300
  treat_missing_data  = "notBreaching"
  alarm_actions       = var.pipeline_monitoring_alarm_actions
  dimensions          = { FunctionName = aws_lambda_function.trigger_glue.function_name }
}

resource "aws_cloudwatch_log_group" "glue_failures" {
  count = var.enable_pipeline_monitoring ? 1 : 0

  name              = "/aws/events/${local.name}/glue-failures"
  retention_in_days = 14
}

resource "aws_cloudwatch_event_rule" "glue_failures" {
  count = var.enable_pipeline_monitoring ? 1 : 0

  name        = "${local.name}-glue-failures"
  description = "Capture terminal unsuccessful runs of this Glue job, regardless of trigger."
  event_pattern = jsonencode({
    source        = ["aws.glue"]
    "detail-type" = ["Glue Job State Change"]
    detail = {
      jobName = [aws_glue_job.transform.name]
      state   = ["FAILED", "TIMEOUT", "STOPPED"]
    }
  })
}

resource "aws_cloudwatch_log_resource_policy" "glue_failures" {
  count = var.enable_pipeline_monitoring ? 1 : 0

  policy_name = "${local.name}-glue-event-logs"
  policy_document = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = ["events.amazonaws.com", "delivery.logs.amazonaws.com"] }
      Action    = ["logs:CreateLogStream", "logs:PutLogEvents"]
      Resource  = "${aws_cloudwatch_log_group.glue_failures[0].arn}:*"
    }]
  })
}

resource "aws_cloudwatch_event_target" "glue_failures" {
  count = var.enable_pipeline_monitoring ? 1 : 0

  rule      = aws_cloudwatch_event_rule.glue_failures[0].name
  target_id = "GlueFailureLogs"
  arn       = aws_cloudwatch_log_group.glue_failures[0].arn

  # Only retain identifiers and status, not Glue error text or any payload.
  input_transformer {
    input_paths = {
      job    = "$.detail.jobName"
      run    = "$.detail.jobRunId"
      status = "$.detail.state"
      time   = "$.time"
    }
    input_template = <<-JSON
      {"timestamp":<time>,"message":"Glue job <job> run <run> ended with <status>"}
    JSON
  }

  depends_on = [aws_cloudwatch_log_resource_policy.glue_failures]
}

resource "aws_cloudwatch_dashboard" "pipeline" {
  count = var.enable_pipeline_monitoring ? 1 : 0

  dashboard_name = "${local.name}-monitoring-${local.region}"
  dashboard_body = jsonencode({
    widgets = [{
      type   = "metric"
      x      = 0
      y      = 0
      width  = 12
      height = 6
      properties = {
        title  = "Step Functions execution outcomes"
        region = local.region
        stat   = "Sum"
        period = 300
        metrics = [
          for name in ["ExecutionsSucceeded", "ExecutionsFailed", "ExecutionsTimedOut", "ExecutionsAborted"] :
          ["AWS/States", name, "StateMachineArn", aws_sfn_state_machine.pipeline.arn]
        ]
      }
    }, {
      type   = "metric"
      x      = 12
      y      = 0
      width  = 12
      height = 6
      properties = {
        title  = "Glue trigger Lambda invocations and errors"
        region = local.region
        stat   = "Sum"
        period = 300
        metrics = [
          for name in ["Invocations", "Errors"] :
          ["AWS/Lambda", name, "FunctionName", aws_lambda_function.trigger_glue.function_name]
        ]
      }
    }]
  })
}

output "pipeline_monitoring_dashboard_name" {
  description = "CloudWatch dashboard name; null until monitoring is enabled."
  value       = try(aws_cloudwatch_dashboard.pipeline[0].dashboard_name, null)
}

output "pipeline_monitoring_glue_failure_log_group" {
  description = "CloudWatch log group for Glue terminal failures; null until monitoring is enabled."
  value       = try(aws_cloudwatch_log_group.glue_failures[0].name, null)
}
