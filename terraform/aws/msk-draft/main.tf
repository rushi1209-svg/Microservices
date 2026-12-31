# DRAFT: Amazon MSK for the stream processors (POC-10).
#
# NOT APPLIED, NOT VALIDATED, NOT WIRED IN. Written without a real AWS account and
# without a Terraform binary. Nothing in the repo refers to this folder. It is a
# separate root module on purpose, so the existing `terraform/aws` plan is unchanged.
# Before use: confirm the client actually runs MSK (POC-10 open items O1 and O2),
# then run `terraform init && terraform validate && terraform plan`.
#
# What it builds (see README.md for the flow):
#   - a customer-managed KMS key (MSK data at rest, and the SCRAM secret: MSK refuses
#     a SCRAM secret encrypted with the default aws/secretsmanager key)
#   - a security group that allows the SASL/SCRAM-over-TLS port from named client SGs only
#   - an MSK cluster: 3 brokers over 3 AZs, TLS only, SASL/SCRAM-SHA-512, logs, Prometheus exporters
#   - a SCRAM secret CONTAINER (no value in Terraform or state, same rule as ../secrets.tf)
terraform {
  required_version = ">= 1.6"
  required_providers {
    aws = { source = "hashicorp/aws", version = "~> 5.0" }
  }
}

provider "aws" {
  region = var.region
}

data "aws_caller_identity" "current" {}

locals {
  name = "${var.name_prefix}-${var.environment}"
}

# ---------------- KMS ----------------
resource "aws_kms_key" "msk" {
  description             = "MSK ${local.name}: broker storage and SCRAM secret"
  enable_key_rotation     = true
  deletion_window_in_days = 14
}

resource "aws_kms_alias" "msk" {
  name          = "alias/${local.name}-msk"
  target_key_id = aws_kms_key.msk.key_id
}

# ---------------- Network ----------------
resource "aws_security_group" "msk" {
  name        = "${local.name}-msk"
  description = "MSK brokers: SASL/SCRAM over TLS from the allowed client security groups"
  vpc_id      = var.vpc_id
}

# 9096 = SASL/SCRAM over TLS. One rule per allowed client SG (for example the EKS node SG).
resource "aws_vpc_security_group_ingress_rule" "scram" {
  for_each                     = toset(var.client_security_group_ids)
  security_group_id            = aws_security_group.msk.id
  referenced_security_group_id = each.value
  from_port                    = 9096
  to_port                      = 9096
  ip_protocol                  = "tcp"
  description                  = "Kafka SASL/SCRAM over TLS from ${each.value}"
}

# Brokers talk to each other over the same security group.
resource "aws_vpc_security_group_ingress_rule" "self" {
  security_group_id            = aws_security_group.msk.id
  referenced_security_group_id = aws_security_group.msk.id
  ip_protocol                  = "-1"
  description                  = "Broker to broker"
}

resource "aws_vpc_security_group_egress_rule" "self" {
  security_group_id            = aws_security_group.msk.id
  referenced_security_group_id = aws_security_group.msk.id
  ip_protocol                  = "-1"
  description                  = "Broker to broker"
}

# ---------------- Broker configuration ----------------
resource "aws_msk_configuration" "this" {
  name           = "${local.name}-config"
  kafka_versions = [var.kafka_version]

  # Topics are created on purpose (the processors expect fixed names and partition
  # counts), never by a typo in a client. Partitions default to 6 to match the KEDA
  # test: maxReplicas must not exceed the partition count.
  server_properties = <<-EOT
    auto.create.topics.enable=false
    default.replication.factor=3
    min.insync.replicas=2
    num.partitions=6
    log.retention.hours=168
  EOT
}

# ---------------- Logs ----------------
resource "aws_cloudwatch_log_group" "msk" {
  name              = "/aws/msk/${local.name}"
  retention_in_days = var.log_retention_days
  kms_key_id        = aws_kms_key.msk.arn
}

# ---------------- Cluster ----------------
resource "aws_msk_cluster" "this" {
  cluster_name           = local.name
  kafka_version          = var.kafka_version
  number_of_broker_nodes = var.broker_count # must be a multiple of the number of subnets

  broker_node_group_info {
    instance_type   = var.broker_instance_type
    client_subnets  = var.subnet_ids
    security_groups = [aws_security_group.msk.id]
    storage_info {
      ebs_storage_info {
        volume_size = var.broker_volume_gb
      }
    }
  }

  configuration_info {
    arn      = aws_msk_configuration.this.arn
    revision = aws_msk_configuration.this.latest_revision
  }

  client_authentication {
    unauthenticated = false
    sasl {
      scram = true # SCRAM-SHA-512 only. MSK does not offer SASL/PLAIN.
    }
  }

  encryption_info {
    encryption_at_rest_kms_key_arn = aws_kms_key.msk.arn
    encryption_in_transit {
      client_broker = "TLS"
      in_cluster    = true
    }
  }

  enhanced_monitoring = "PER_TOPIC_PER_BROKER"

  # Broker and node metrics for Prometheus. These are NOT consumer-group lag metrics:
  # the dashboard's kafka_consumergroup_lag still needs a kafka-exporter (POC-10 O11).
  open_monitoring {
    prometheus {
      jmx_exporter { enabled_in_broker = true }
      node_exporter { enabled_in_broker = true }
    }
  }

  logging_info {
    broker_logs {
      cloudwatch_logs {
        enabled   = true
        log_group = aws_cloudwatch_log_group.msk.name
      }
    }
  }
}

# ---------------- SCRAM credentials ----------------
# Container only. Set the value out of band, as the other secrets do:
#   aws secretsmanager put-secret-value --secret-id AmazonMSK_<name>_processors \
#     --secret-string '{"username":"processors","password":"<value>"}'
# MSK requires the name to start with "AmazonMSK_" and a customer-managed KMS key.
resource "aws_secretsmanager_secret" "scram" {
  name                    = "AmazonMSK_${local.name}_processors"
  kms_key_id              = aws_kms_key.msk.arn
  recovery_window_in_days = 7
}

# Switch on only AFTER the secret has a value: MSK validates the secret's content
# when it is associated, so associating an empty container fails.
resource "aws_msk_scram_secret_association" "this" {
  count           = var.associate_scram_secret ? 1 : 0
  cluster_arn     = aws_msk_cluster.this.arn
  secret_arn_list = [aws_secretsmanager_secret.scram.arn]
}
