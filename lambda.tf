data "aws_caller_identity" "current" {}

resource "terraform_data" "lambda_zip" {
  count            = var.lambda_s3_bucket == null ? 1 : 0
  triggers_replace = [var.lambda_zip_url, var.lambda_zip_sha256]

  lifecycle {
    precondition {
      condition     = var.lambda_zip_url != null && var.lambda_zip_sha256 != null
      error_message = "lambda_zip_url and lambda_zip_sha256 are required when lambda_s3_bucket is null."
    }
  }

  provisioner "local-exec" {
    environment = {
      ZIP_PATH     = "${path.module}/lambda.zip"
      ZIP_URL      = try(coalesce(var.lambda_zip_url), "")
      EXPECTED_SHA = try(coalesce(var.lambda_zip_sha256), "")
    }
    command = <<-EOT
      set -eu
      curl -fsSL -o "$ZIP_PATH" "$ZIP_URL"
      ACTUAL_SHA="$(openssl dgst -sha256 -binary "$ZIP_PATH" | openssl base64 -A)"
      if [ "$ACTUAL_SHA" != "$EXPECTED_SHA" ]; then
        rm -f "$ZIP_PATH"
        echo "SHA-256 mismatch for $ZIP_URL: expected $EXPECTED_SHA, got $ACTUAL_SHA" >&2
        exit 1
      fi
    EOT
  }
}

resource "aws_cloudwatch_log_group" "lambda" {
  name              = "/aws/lambda/${var.name_prefix}-${var.environment}"
  retention_in_days = 14
}

resource "aws_lambda_function" "api" {
  function_name    = "${var.name_prefix}-${var.environment}"
  role             = aws_iam_role.lambda.arn
  runtime          = "nodejs22.x"
  handler          = "index.handler"
  architectures    = ["arm64"]
  filename         = var.lambda_s3_bucket == null ? "${path.module}/lambda.zip" : null
  s3_bucket        = var.lambda_s3_bucket
  s3_key           = var.lambda_s3_key
  source_code_hash = var.lambda_zip_sha256
  timeout          = 10
  memory_size      = var.memory_size

  environment {
    variables = {
      TABLE_NAME                      = aws_dynamodb_table.cap_table.name
      EVENT_BUS_NAME                  = aws_cloudwatch_event_bus.cap_bus.name
      DEFAULT_HARD_CAP_MICRO_USD      = tostring(floor(var.default_hard_cap_usd * 1000000))
      BREACH_ALERT_COOLDOWN_SECONDS   = "300"
      SOFT_WARN_PCT                   = tostring(var.soft_warn_pct)
      DEFAULT_RUN_HARD_CAP_MICRO_USD  = var.default_run_hard_cap_usd == null ? "" : tostring(floor(var.default_run_hard_cap_usd * 1000000))
      CONTROL_PLANE_EVENT_BUS_ARN     = var.control_plane_event_bus_arn == null ? "" : var.control_plane_event_bus_arn
      METERHOLD_SHARED_KEY_SECRET_ARN = var.shared_key_secret_arn == null ? "" : var.shared_key_secret_arn
      RATE_CARD_JSON                  = var.rate_card_json == null ? "" : var.rate_card_json
      TENANT_CAPS_JSON                = var.tenant_caps_json == null ? "" : var.tenant_caps_json
      TRUST_BAGGAGE_HEADERS           = var.trust_baggage_headers ? "true" : "false"
      AUTO_THROTTLE_ON_SOFT_WARN      = var.auto_throttle_on_soft_warn ? "true" : "false"
    }
  }

  lifecycle {
    precondition {
      condition     = (var.lambda_s3_bucket == null) == (var.lambda_s3_key == null)
      error_message = "lambda_s3_bucket and lambda_s3_key must either both be set or both be null."
    }
    precondition {
      condition     = var.lambda_s3_bucket != null || (var.lambda_zip_url != null && var.lambda_zip_sha256 != null)
      error_message = "Either lambda_s3_bucket and lambda_s3_key or lambda_zip_url and lambda_zip_sha256 must be provided."
    }
    precondition {
      condition     = var.lambda_s3_bucket == null || var.lambda_zip_url == null
      error_message = "Specify either lambda_s3_bucket/lambda_s3_key or lambda_zip_url, not both."
    }
  }

  depends_on = [aws_cloudwatch_log_group.lambda, terraform_data.lambda_zip]
}
