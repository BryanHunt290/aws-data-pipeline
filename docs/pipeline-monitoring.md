# Pipeline monitoring

`infrastructure/terraform/monitoring.tf` is off by default. It does not change job scheduling, retries, data validation, or the S3 data itself. This is infrastructure code, not a record of a live deployment.

| Question | Where to look |
| --- | --- |
| Did a Step Functions execution fail, time out or get aborted? | CloudWatch alarms for this state machine; open its execution history for the failing state and error. |
| Did the Glue ETL run fail, time out, or get stopped? | The Glue failure log group records the job and run IDs for the transform job, whether it was started by Lambda, Step Functions, or manually. Open the corresponding Glue job run and its error logs for details. |
| Did the Lambda trigger itself error? | The trigger error alarm and Lambda logs. A successful Lambda invocation only indicates the trigger returned successfully, not that Glue finished. |

To review without creating AWS resources, run `terraform init -backend=false` and `terraform validate` from `infrastructure/terraform`. To preview changes in the intended sandbox account, review `terraform plan -var='enable_pipeline_monitoring=true'` with the normal workspace and credentials. Do not apply to production or run against real sales data just to demonstrate monitoring. Dashboard, alarms and log ingestion can incur charges. For push notifications, provide an approved SNS topic ARN in `pipeline_monitoring_alarm_actions` and configure its topic access and subscriptions; without it, alarms are console-only. A Glue log entry is not a push alert. State-machine and Glue signals for one incident can overlap.

## Sandbox acceptance checklist (not yet run)
1. Verify a successful synthetic run increments Step Functions success and does not generate a Glue failure entry.
2. Use an isolated, synthetic failure to confirm a Step Functions alarm and a Glue log entry with the correct job/run ID; cross-check the error in Glue. Separately test a direct Glue run to verify the Lambda-independent event filter.
3. Confirm an event from a different Glue job does not show up, and that no raw input, output, or original Glue error body is copied to the dedicated failure log.
4. If SNS actions were configured, verify actual delivery to a test subscriber, then restore the agreed sandbox settings.

CloudWatch metrics and AWS service events can be delayed or delivered best effort. Missing metrics alone do not prove pipeline health. This monitors unsuccessful technical runs, not late inputs, missing records, or incorrect sales totals. Reconcile those at the data layer before trusting the published report.
