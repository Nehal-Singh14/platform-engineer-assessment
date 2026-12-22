# Monitoring and Alerting Plan

## Service-level targets

- API p95 latency: below 800 ms during the 09:00 peak.
- HTTP 5xx response rate: below 1% over the measurement window.
- The system should continue serving through a single-AZ failure.
- Track queue delay separately because a fast `202 Accepted` response does not mean the application row is already committed.

## Metrics, windows and first actions

| Target / signal | Metric and threshold | Window / evaluation | First action |
|---|---|---|---|
| API latency | ALB target response time p95 > 800 ms | 5 minutes, 3 of 5 periods | Check target health, ECS CPU/memory, downstream latency; scale API tasks if saturated |
| API errors | 5xx / total requests > 1% | 5 minutes, 3 of 5 periods; ignore periods with very low request volume | Check ALB target 5xx, application error logs and recent deployment; rollback if correlated |
| API capacity | ECS CPU > 70% or memory > 75% | 5 minutes | Check task count and autoscaling; scale out and verify capacity across both AZs |
| Queue backlog | SQS oldest-message age > 60 seconds OR visible messages rising for 5 minutes | 5 minutes | Scale workers, inspect worker errors and DB connection pressure |
| Database | RDS CPU > 75%, free storage low, or connections > 80% of configured limit | 5 minutes | Inspect slow queries, pool use, locks and RDS Proxy metrics; avoid blindly increasing connections |
| AZ resilience | Healthy ALB targets below minimum in either AZ, or synthetic check fails | 2 consecutive checks | Verify surviving-AZ capacity and ECS placement; invoke incident procedure |
| DLQ | Any message visible in DLQ | Immediate | Inspect failure reason using opaque message ID; fix and redrive only after validation |

Thresholds are initial operational values and must be tuned from load-test baselines. The 5xx SLO is a ratio, not just a raw count. Create CloudWatch alarms and an SNS notification route to the on-call channel.

## Dashboards

Create a CloudWatch dashboard with:
- ALB request count, target response-time p50/p95/p99, healthy host count, target 5xx and ELB 5xx.
- ECS desired/running task count, CPU, memory, restarts and deployment events, split by AZ.
- SQS visible/in-flight messages, oldest-message age, sent/received/deleted counts and DLQ depth.
- RDS CPU, free storage, database connections, read/write latency, replica/failover events and RDS Proxy connection metrics.
- Synthetic end-to-end submission check and queue-to-database completion delay.

## Request tracing without exposing student data

- Generate a random correlation/request ID at the API edge and propagate it through API, SQS message attributes, worker and database-operation logs.
- Use AWS X-Ray or OpenTelemetry trace context for distributed traces.
- Log only request ID, route template, status code, duration, retry count and opaque internal identifiers where necessary.
- Never log student names, email addresses, phone numbers, authentication tokens, request bodies or raw student IDs.
- Apply retention limits, encryption, access controls and audit access to logs. Restrict trace sampling and redact sensitive attributes.

## Test plan

1. Run 200 requests/second for 30 minutes and verify p95 < 800 ms and 5xx < 1%.
2. Simulate slow clients and retry storms; confirm exponential backoff with jitter and bounded retries.
3. Deliver the same queue message more than once; confirm only one `(student_id, job_id)` row exists.
4. Stop a worker during processing; confirm visibility timeout/redelivery does not create duplicates.
5. Run an AZ impairment exercise in a controlled environment and confirm the other AZ continues serving.
6. Restore an RDS snapshot to a temporary instance and record RTO/RPO.
