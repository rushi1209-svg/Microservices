# AWS side of POC-07b: Secrets Manager (with DR replication and rotation hooks),
# the IAM role External Secrets Operator uses, and one least-privilege IAM role per
# service bound through EKS Pod Identity.
#
# NOT APPLIED OR TESTED: Minikube has no AWS. Review and run against a real
# account/EKS cluster. Secret VALUES are never in Terraform or its state: create
# the secret containers here, then set values out of band (see README.md).
terraform {
  required_version = ">= 1.6"
  required_providers {
    aws = { source = "hashicorp/aws", version = "~> 5.0" }
  }
}

provider "aws" {
  region = var.region
}

variable "region" {
  type    = string
  default = "us-east-1"
}

variable "dr_region" {
  description = "Secrets Manager replicates every secret here for disaster recovery."
  type        = string
  default     = "us-west-2"
}

variable "cluster_name" {
  description = "EKS cluster the Pod Identity associations attach to."
  type        = string
}

variable "environments" {
  type    = list(string)
  default = ["dev", "stage", "prod"]
}

variable "kms_key_arn" {
  description = "Optional customer-managed key for the secrets (null = AWS managed key)."
  type        = string
  default     = null
}

variable "rotation_lambda_arn" {
  description = <<-EOT
    Lambda that rotates the database password (changes it in AWS AND runs ALTER ROLE
    in PostgreSQL). For RDS use an AWS-provided rotation template; for the in-cluster
    PostgreSQL a custom function is needed. null = no automatic rotation.
  EOT
  type        = string
  default     = null
}

variable "rotation_days" {
  type    = number
  default = 30
}

# One entry per Kubernetes service account (namespace = environment).
# Add the AWS permissions each service genuinely needs; nothing is shared.
variable "services" {
  type = map(object({
    s3_evidence_buckets = optional(list(string), []) # bucket names, read/write
    extra_policy_json   = optional(string)           # any other statement JSON
  }))
  default = {
    "user-service"  = {}
    "order-service" = {}
    # Example of a service that needs the S3 evidence bucket:
    # "citizen-services" = { s3_evidence_buckets = ["acme-citizen-evidence"] }
  }
}

data "aws_caller_identity" "current" {}

locals {
  secret_prefix = "microservices"
  # One db-credentials secret per environment; the rest are cluster-level.
  secret_names = concat(
    [for e in var.environments : "${local.secret_prefix}/${e}/db-credentials"],
    [for n in ["grafana-admin", "grafana-postgres", "alertmanager-config", "postgres-credentials", "rollouts-notification", "superset-env", "order-simulator"] :
    "${local.secret_prefix}/infra/${n}"]
  )
  service_bindings = {
    for pair in setproduct(keys(var.services), var.environments) :
    "${pair[0]}-${pair[1]}" => { service = pair[0], env = pair[1] }
  }
}

variable "dr_kms_key_arn" {
  description = "Customer-managed key in dr_region for the replicas (keys are regional). null = AWS managed key."
  type        = string
  default     = null
}
