# AWS Deployment Architecture

## 1. Proposed architecture

```mermaid
flowchart TB
    U[Students / Browsers] --> R53[Route 53 DNS]
    R53 --> ALB[Public Application Load Balancer<br/>HTTPS :443]
    subgraph VPC["VPC — two Availability Zones"]
      subgraph AZA["Availability Zone A"]
        ALB
        A1[Private ECS Fargate API tasks]
        W1[Private ECS worker tasks]
        P1[Private route / NAT gateway A]
      end
      subgraph AZB["Availability Zone B"]
        A2[Private ECS Fargate API tasks]
        W2[Private ECS worker tasks]
        P2[Private route / NAT gateway B]
      end
      Q[SQS application-submission queue<br/>managed AWS service]
      RP[RDS Proxy]
      DB[(RDS for PostgreSQL<br/>Multi-AZ primary + standby)]
    end
    ALB -->|HTTP :8080 from ALB SG| A1
    ALB -->|HTTP :8080 from ALB SG| A2
    A1 -->|SendMessage via HTTPS :443| Q
    A2 -->|SendMessage via HTTPS :443| Q
    Q -->|Receive/Delete via HTTPS :443| W1
    Q -->|Receive/Delete via HTTPS :443| W2
    W1 -->|PostgreSQL :5432| RP
    W2 -->|PostgreSQL :5432| RP
    RP --> DB
    A1 -. metrics/logs/traces .-> CW[CloudWatch / X-Ray]
    A2 -. metrics/logs/traces .-> CW
    W1 -. metrics/logs/traces .-> CW
    W2 -. metrics/logs/traces .-> CW
```

## 2. Request and availability flow

1. Route 53 resolves the API hostname to the public Application Load Balancer (ALB).
2. The ALB terminates TLS on port 443 and forwards requests to healthy API tasks on port 8080.
3. API tasks run in private subnets in both AZs. They authenticate the student, validate the request and publish an opaque submission message to SQS.
4. The API returns `202 Accepted` and a request ID only after SQS confirms the message was accepted. The client can query status using that request ID.
5. Worker tasks in both AZs consume messages and write to PostgreSQL through RDS Proxy.
6. SQS visibility timeout, bounded retries and a dead-letter queue (DLQ) handle transient worker failures. The worker is idempotent; a unique database constraint on `(student_id, job_id)` prevents duplicate applications when SQS redelivers a message.
7. RDS Multi-AZ provides a synchronous standby in another AZ and automatic failover. ECS tasks and the ALB span both AZs, so one AZ failure should not remove the entire API. The design still needs a failover/load test.

## 3. Network, routes, ports and allowed sources

| Component | Subnet / exposure | Port | Allowed source / destination |
|---|---|---:|---|
| ALB | Public subnets in AZ A and AZ B | 443 inbound | Internet (`0.0.0.0/0`); redirect HTTP 80 to HTTPS if enabled |
| ECS API tasks | Private application subnets | 8080 inbound | ALB security group only |
| ECS worker tasks | Private application subnets | No inbound listener required | Outbound to SQS and RDS Proxy |
| RDS Proxy | Private database subnets | 5432 | ECS worker security group only (API SG only if API performs DB reads) |
| RDS PostgreSQL | Isolated private DB subnets | 5432 | RDS Proxy security group only |
| AWS APIs (SQS, ECR, CloudWatch, Secrets Manager) | VPC endpoints where practical | 443 | Private workloads via endpoint policies / task roles |
| NAT gateway | Public subnet, one per AZ for resilient egress | 443 outbound | Private subnet route table; no unsolicited inbound |

**Routes:** Public subnet route tables use the Internet Gateway. Private application subnet route tables use same-AZ NAT gateways only when a required AWS service cannot be reached through a VPC endpoint. Isolated database subnets have no direct internet route. Prefer VPC endpoints for SQS, ECR, CloudWatch Logs, Secrets Manager and STS where supported.

## 4. Scaling for the 200 requests/second burst

- Keep at least two API tasks running, distributed across AZs. Use ECS Service Auto Scaling based on ALB requests per target, CPU and memory; configure a scheduled pre-scale before the known 09:00 opening and scale-in only after the 30-minute burst.
- Load-test at 200 requests/second for at least 30 minutes, including slow clients and retry behaviour. Determine task count from measured throughput, not guesswork.
- Use SQS to absorb short write bursts and decouple API response time from database write time. Set queue retention, visibility timeout, redrive policy and DLQ alarm. Scale workers on `ApproximateNumberOfMessagesVisible` and age of oldest message.
- Apply client exponential backoff with jitter and a maximum retry count. Respect `Retry-After` for throttling. Do not retry non-retryable validation errors.
- Configure ALB health checks and ECS health checks. Use connection pooling through RDS Proxy and monitor DB CPU, connections, storage and queue age.

## 5. IAM and secrets

- Use separate least-privilege ECS task roles: API role can send to the one SQS queue; worker role can receive/delete from that queue and connect to the intended database secret.
- GitHub Actions assumes a narrowly scoped AWS deployment role using GitHub OIDC; do not store long-lived AWS access keys in GitHub.
- Store DB credentials in AWS Secrets Manager and encrypt secrets, SQS and RDS storage with KMS. Rotate credentials.
- Restrict security-group rules by security-group reference, not broad CIDR ranges. Enable CloudTrail and audit role changes.

## 6. One cost trade-off

Running NAT gateways in both AZs, Multi-AZ RDS, RDS Proxy and minimum ECS capacity increases baseline cost. It is an intentional availability trade-off: a single NAT gateway is cheaper but can become a cross-AZ dependency and a failure/cost hotspot. VPC endpoints and right-sized autoscaling can reduce recurring NAT and compute costs. Confirm actual cost with AWS Pricing Calculator before any real deployment.

## 7. Limitations and validation

- `202 Accepted` means queued, not yet persisted. The UI must show a pending state and poll a status endpoint. If the product requires immediate committed confirmation, use a synchronous database write path and load-test it separately.
- SQS Standard can deliver duplicates and out of order; database constraints and idempotent worker logic are mandatory.
- Multi-AZ protects against an AZ outage, not regional failure or accidental data deletion. Backups and restore drills remain necessary.
- Validate with a 200-RPS/30-minute load test, slow-client retry test, duplicate-message test, worker crash test, AZ impairment exercise, and RDS restore drill. Confirm p95 < 800 ms and 5xx < 1% during the defined peak.
