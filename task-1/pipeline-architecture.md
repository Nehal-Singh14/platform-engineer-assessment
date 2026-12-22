# CI/CD Architecture

## Successful release path

```mermaid
flowchart TD
    A[Developer commit / pull request] --> B[GitHub Actions]
    B --> C[Lint + unit tests + dependency scan]
    C -->|pass| D[Build Docker image]
    D --> E[Tag with immutable Git SHA]
    E --> F[Push image to Amazon ECR]
    F --> G[Deploy to staging ECS service]
    G --> H[Smoke tests + health checks]
    H -->|pass + approval| I[Deploy production ECS service]
    I --> J[Production health check]
    J -->|healthy| K[Release complete]
    C -->|fail| X[Stop pipeline]
    H -->|fail| X
```

## Rollback path

```mermaid
flowchart TD
    A[Production deployment] --> B[ALB / ECS health check]
    B -->|healthy| C[Keep new image]
    B -->|failed| D[Stop / fail deployment]
    D --> E[Select previous known-good ECR image digest]
    E --> F[Update ECS service to previous task definition]
    F --> G[Wait for steady state]
    G --> H[Health check]
    H -->|pass| I[Rollback complete + notify]
    H -->|fail| J[Escalate to on-call; keep service protected]
```

## Notes

- Images are tagged with the full commit SHA; production should deploy an immutable image digest, not `latest`.
- GitHub OIDC is used to assume the AWS role; no long-lived AWS credentials are stored in repository secrets.
- Production approval is a GitHub Environment protection rule.
- The rollback step below is pseudocode because the exact ECS service, task-definition naming and deployment strategy must be configured in the target account.
- **Untested:** This design file is not executed against an AWS account. Replace placeholders and validate in a non-production environment.
