# EKS Pod Identity: the trust principal is pods.eks.amazonaws.com. There is no OIDC
# provider and no annotation on the ServiceAccount; an aws_eks_pod_identity_association
# links (cluster, namespace, service account) to a role.
data "aws_iam_policy_document" "pod_identity_trust" {
  statement {
    actions = ["sts:AssumeRole", "sts:TagSession"]
    principals {
      type        = "Service"
      identifiers = ["pods.eks.amazonaws.com"]
    }
  }
}

# ---- External Secrets Operator: read the microservices/* secrets, nothing else ----
data "aws_iam_policy_document" "eso" {
  statement {
    actions   = ["secretsmanager:GetSecretValue", "secretsmanager:DescribeSecret"]
    resources = ["arn:aws:secretsmanager:${var.region}:${data.aws_caller_identity.current.account_id}:secret:${local.secret_prefix}/*"]
  }
  dynamic "statement" {
    for_each = var.kms_key_arn == null ? [] : [1]
    content {
      actions   = ["kms:Decrypt"]
      resources = [var.kms_key_arn]
    }
  }
}

resource "aws_iam_role" "eso" {
  name               = "${var.cluster_name}-external-secrets"
  assume_role_policy = data.aws_iam_policy_document.pod_identity_trust.json
}

resource "aws_iam_role_policy" "eso" {
  role   = aws_iam_role.eso.id
  policy = data.aws_iam_policy_document.eso.json
}

resource "aws_eks_pod_identity_association" "eso" {
  cluster_name    = var.cluster_name
  namespace       = "external-secrets"
  service_account = "external-secrets"
  role_arn        = aws_iam_role.eso.arn
}

# ---- One role per service per environment, only the permissions it needs ----
data "aws_iam_policy_document" "service" {
  for_each = var.services

  # Empty by default: a service with no AWS needs gets a role with no permissions.
  dynamic "statement" {
    for_each = length(each.value.s3_evidence_buckets) == 0 ? [] : [1]
    content {
      sid       = "EvidenceObjects"
      actions   = ["s3:GetObject", "s3:PutObject", "s3:AbortMultipartUpload"]
      resources = [for b in each.value.s3_evidence_buckets : "arn:aws:s3:::${b}/*"]
    }
  }
  dynamic "statement" {
    for_each = length(each.value.s3_evidence_buckets) == 0 ? [] : [1]
    content {
      sid       = "EvidenceList"
      actions   = ["s3:ListBucket"]
      resources = [for b in each.value.s3_evidence_buckets : "arn:aws:s3:::${b}"]
    }
  }
  # A policy must have at least one statement.
  statement {
    sid       = "AllowGetCallerIdentity"
    actions   = ["sts:GetCallerIdentity"]
    resources = ["*"]
  }
}

resource "aws_iam_role" "service" {
  for_each           = local.service_bindings
  name               = "${var.cluster_name}-${each.key}"
  assume_role_policy = data.aws_iam_policy_document.pod_identity_trust.json
}

resource "aws_iam_role_policy" "service" {
  for_each = local.service_bindings
  role     = aws_iam_role.service[each.key].id
  policy   = data.aws_iam_policy_document.service[each.value.service].json
}

resource "aws_eks_pod_identity_association" "service" {
  for_each        = local.service_bindings
  cluster_name    = var.cluster_name
  namespace       = each.value.env # one namespace per environment (dev/stage/prod)
  service_account = each.value.service
  role_arn        = aws_iam_role.service[each.key].arn
}
