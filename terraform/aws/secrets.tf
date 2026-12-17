# Secret containers only. No aws_secretsmanager_secret_version here on purpose:
# that would put the value in Terraform state. Set values with
#   aws secretsmanager put-secret-value --secret-id <name> --secret-string '{"password":"..."}'
resource "aws_secretsmanager_secret" "this" {
  for_each   = toset(local.secret_names)
  name       = each.key
  kms_key_id = var.kms_key_arn

  # DR: every secret (and every new version) is replicated to the second region.
  replica {
    region     = var.dr_region
    kms_key_id = var.dr_kms_key_arn
  }

  recovery_window_in_days = 7
}

# Automatic rotation for the per-environment database passwords only.
resource "aws_secretsmanager_secret_rotation" "db" {
  for_each = var.rotation_lambda_arn == null ? {} : {
    for e in var.environments : e => aws_secretsmanager_secret.this["${local.secret_prefix}/${e}/db-credentials"].id
  }
  secret_id           = each.value
  rotation_lambda_arn = var.rotation_lambda_arn
  rotation_rules {
    automatically_after_days = var.rotation_days
  }
}
