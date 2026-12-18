# terraform-aws-meterhold

Applies MeterHold into the caller's AWS account. The module downloads a published Lambda zip. It does not run a Node build.

```hcl
module "meterhold" {
  source = "git::https://github.com/masterkarr/terraform-aws-meterhold.git?ref=v0.3.1"

  lambda_zip_url    = "https://github.com/masterkarr/meterhold/releases/download/v0.3.1/lambda.zip"
  lambda_zip_sha256 = "<base64 sha256 printed on the release>"
}
```

Required variables are `lambda_zip_url` and `lambda_zip_sha256`. The default name prefix is `meterhold`. Ingress is `http_api` with IAM auth. `function_url` is the zero per-request alternative.

The zip is the `lambda.zip` asset on the matching MeterHold release. Idle cost stays at DynamoDB on-demand and Lambda duration. There is no NAT gateway and no database server.

MIT License. MeterHold is a trademark of Composite Logic LLC.
