output "cluster_arn" {
  value = aws_msk_cluster.this.arn
}

# Goes into helm/processor values as config.KAFKA_BROKERS (replacing the placeholder
# kafka.kafka.svc.cluster.local:9092), with sasl=scram_sha512 and tls=true.
output "bootstrap_brokers_sasl_scram" {
  value = aws_msk_cluster.this.bootstrap_brokers_sasl_scram
}

output "scram_secret_name" {
  description = "Put username/password here, then let External Secrets or the processors read it."
  value       = aws_secretsmanager_secret.scram.name
}
