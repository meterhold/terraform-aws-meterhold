# terraform-aws-meterhold

Terraform module that deploys **[MeterHold™](https://github.com/meterhold/meterhold)** — an in-VPC B2B AI gross-margin, per-tenant credit hold, and agent cost circuit-breaker engine — directly into your AWS account.

The module downloads a published `lambda.zip` release artifact directly (no local Node.js build required) and provisions:
- One on-demand (`PAY_PER_REQUEST`) DynamoDB table with sparse `GSI1`, PITR, SSE, TTL, and optional DynamoDB Streams (`enable_ledger_stream`)
- One 512 MB ARM64 Node.js 22 Lambda function with 14-day CloudWatch Logs retention, Shadow/Enforce rollout toggle (`enforcement_mode`), and least-privilege IAM (zero `dynamodb:Scan`)
- One EventBridge bus for monthly threshold (`BudgetThresholdReached`) and breach (`BudgetBreached`) alerts
- Optional CloudWatch Logs metric filters & alarms (`enable_ops_alarms`, `treat_missing_data = "notBreaching"`)
- IAM-signed API Gateway HTTP API (`http_api`, default) or zero per-request Lambda Function URL (`function_url`)

Idle cost stays at `~$0/mo` by default (DynamoDB on-demand + Lambda duration only — no NAT Gateway, no Redis, and no Postgres; optional `enable_ops_alarms = true` adds standard AWS CloudWatch custom metric/alarm charges of `~$2.10/mo` outside AWS Free Tier).

> **Upgrade note (`v0.5.1` → `v0.6.0`):** Zero DynamoDB schema or GSI changes. Adds `enforcement_mode` (`"enforce"` default, `"shadow"` observe-only rollout), opt-in `enable_ops_alarms` (`default = false`, 6 log metric filters + 3 `notBreaching` CloudWatch alarms), non-whitespace `trimspace(...)` S3 preconditions, and atomic `"$ZIP_PATH.tmp"` download + Base64 SHA-256 verification before `mv -f`.

---

## Usage

### Terraform Registry (Recommended)

```hcl
module "meterhold" {
  source  = "meterhold/meterhold/aws"
  version = "~> 0.6.0"

  aws_region        = "us-east-1"
  environment       = "prod"
  lambda_zip_url    = "https://github.com/meterhold/meterhold/releases/download/v0.6.0/lambda.zip"
  lambda_zip_sha256 = "eFrvNzIsHm+VDe8sitjtaSlA01LQHrqxKTlBcaf2sio="

  # Optional Day-1 Shadow Rollout & Ops Alarms:
  # enforcement_mode           = "shadow" # flip to "enforce" after observing real traffic
  # enable_ops_alarms          = true
  # ingress_type               = "function_url"
  # enable_ledger_stream       = true
  # auto_throttle_on_soft_warn = true
}
```

### Direct Git Source (Pinned to `v0.6.0`)

```hcl
module "meterhold" {
  source = "git::https://github.com/meterhold/terraform-aws-meterhold.git?ref=v0.6.0"

  aws_region        = "us-east-1"
  environment       = "prod"
  lambda_zip_url    = "https://github.com/meterhold/meterhold/releases/download/v0.6.0/lambda.zip"
  lambda_zip_sha256 = "eFrvNzIsHm+VDe8sitjtaSlA01LQHrqxKTlBcaf2sio="
}
```

---

## Requirements

| Name | Version |
| :--- | :--- |
| `terraform` | `>= 1.7` |
| `aws` (`hashicorp/aws`) | `>= 5.0, < 7.0` |

## Key Inputs

| Name | Required | Default | Description |
| :--- | :---: | :--- | :--- |
| `lambda_zip_url` | Conditional | `null` | HTTPS URL of the MeterHold `lambda.zip` GitHub release asset (`v0.6.0`). Required unless `lambda_s3_bucket` + `lambda_s3_key` are set. |
| `lambda_zip_sha256` | Conditional | `null` | Base64 SHA-256 of `lambda.zip` (verified atomically on `lambda.zip.tmp` before rename). Required when `lambda_zip_url` is set. |
| `lambda_s3_bucket` | No | `null` | Optional S3 bucket hosting `lambda.zip` for air-gapped CI/CD deployments (pair with `lambda_s3_key`). |
| `lambda_s3_key` | No | `null` | Optional S3 object key for `lambda.zip` when deploying from S3. |
| `enforcement_mode` | No | `"enforce"` | `"enforce"` (default hard caps & tier-down) or `"shadow"` (observe-only Day-1 rollout recording `wouldBlockMicroUsd` / `shadowDeniedCount` without `429` budget cutoffs). |
| `enable_ops_alarms` | No | `false` | Opt-in 6 CloudWatch Logs metric filters + 3 CloudWatch alarms (`lambda_errors`, `lambda_duration_p95`, `internal_error_logs`) with `treat_missing_data = "notBreaching"` (`~$2.10/mo` outside AWS Free Tier). |
| `aws_region` | No | `"us-east-1"` | AWS region for the MeterHold stack. |
| `environment` | No | `"dev"` | Environment suffix (`<name_prefix>-<environment>`). |
| `name_prefix` | No | `"meterhold"` | Lowercase alphanumeric/hyphen prefix (`2–32` chars). |
| `memory_size` | No | `512` | ARM64 Lambda memory in MB (`128–10240`). |
| `default_hard_cap_usd` | No | `500` | Default monthly USD cap seeded for tenants without a static override. |
| `ingress_type` | No | `"http_api"` | `"http_api"` (API Gateway) or `"function_url"` (zero per-request fee opt-in). |
| `api_auth_mode` | No | `"AWS_IAM"` | `"AWS_IAM"` (recommended in-account SigV4) or `"NONE"` (requires `shared_key_secret_arn`). |
| `enable_ledger_stream` | No | `false` | Enables DynamoDB Streams (`NEW_AND_OLD_IMAGES`) for Stripe Billing Meters / FinOps export consumers. |
| `trust_baggage_headers` | No | `false` | Opt-in W3C `baggage` (`meterhold-root-run`, `meterhold-root-cap`) hydration behind trusted callers. |
| `auto_throttle_on_soft_warn` | No | `false` | Opt-in automatic transition of `ACTIVE` monthly caps to `THROTTLED` when crossing `soft_warn_pct`. |
| `soft_warn_pct` | No | `80` | Utilization percentage that emits `BudgetThresholdReached`. |
| `default_run_hard_cap_usd` | No | `null` | Optional fallback per-run cap in USD when `runId` omits `runHardCapMicroUsd`. |
| `shared_key_secret_arn` | No | `null` | Secrets Manager ARN read at cold start (required when `api_auth_mode = "NONE"`). |
| `control_plane_event_bus_arn` | No | `null` | Optional secondary EventBridge bus ARN for cross-account AWS Org FinOps hubs. |
| `alert_webhook_sns_arn` | No | `null` | Optional SNS topic ARN subscribed to `BudgetBreached` events. |
| `rate_card_json` | No | `null` | Optional `RATE_CARD_JSON` override (sensitive). |
| `tenant_caps_json` | No | `null` | Optional `TENANT_CAPS_JSON` map of static per-tenant caps. |
| `function_url_principal` | No | `null` | IAM principal allowed to invoke Function URL under `AWS_IAM` (defaults to current account root). |

## Outputs

| Name | Description |
| :--- | :--- |
| `table_name` | DynamoDB table storing caps, reservations, runs, and immutable ledger receipts. |
| `function_name` | ARM64 Node.js 22 Lambda function name. |
| `event_bus_name` | EventBridge bus receiving monthly budget threshold/breach signals. |
| `api_endpoint` | HTTP API endpoint when `ingress_type = "http_api"`. |
| `function_url` | Lambda Function URL when `ingress_type = "function_url"`. |
| `table_stream_arn` | DynamoDB Streams ARN (`NEW_AND_OLD_IMAGES`) when `enable_ledger_stream = true`. |

---

## Documentation & License

- **Terraform Registry:** [registry.terraform.io/modules/meterhold/meterhold/aws](https://registry.terraform.io/modules/meterhold/meterhold/aws/latest)
- **Core Repository & SDKs (TypeScript + Python 3.11+):** [github.com/meterhold/meterhold](https://github.com/meterhold/meterhold)
- **Interactive Margin Simulator & In-VPC Diagnostics:** [compositelogic.com/meterhold](https://www.compositelogic.com/meterhold)

MIT License. © 2026 Composite Logic LLC. MeterHold™ is a trademark of Composite Logic LLC.
