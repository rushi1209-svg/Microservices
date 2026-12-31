# MSK Terraform (DRAFT, not applied)

A starting point for Amazon MSK if the client's Kafka is MSK. **Not validated** (no
Terraform binary or AWS account was available) and **not connected** to anything: it is
a separate root module, so `terraform/aws` is unaffected. See POC-10 open items O1/O2.

## Apply order

```
terraform init
terraform apply -var vpc_id=<vpc> -var 'subnet_ids=["subnet-a","subnet-b","subnet-c"]' \
  -var 'client_security_group_ids=["sg-eks-nodes"]'

# set the SCRAM login (value never enters Terraform state)
aws secretsmanager put-secret-value --secret-id AmazonMSK_microservices-dev_processors \
  --secret-string '{"username":"processors","password":"<value>"}'

terraform apply -var associate_scram_secret=true ...   # now MSK can validate the secret
```

## Then wire the processors

1. Put `terraform output bootstrap_brokers_sasl_scram` into `kafka.bootstrapServers` in each
   `helm/processor/values/*-dev.yaml` (replaces the `kafka.kafka.svc.cluster.local:9092` placeholder).
2. Set `kafka.credentials.remoteKey` to `AmazonMSK_...processors`. The secret holds `username`
   and `password`, the properties the chart already reads. Also confirm the consumer image's own
   SASL/TLS settings: the chart only passes the credentials, the image must use SCRAM and TLS.
3. When enabling KEDA, set `autoscaling.kafka.sasl: scram_sha512` and `autoscaling.kafka.tls: enable`
   (the template renders both; only `plaintext` has been run against a real broker, O2).
4. Add the IAM read permission for that secret to the External Secrets role
   (`../iam.tf` limits it to `microservices/*`, so this secret needs its own statement or a
   name under that prefix; MSK itself requires the `AmazonMSK_` prefix).

## Not covered yet

- **Topics and ACLs.** `auto.create.topics.enable=false`, so create `raw.events.v1`,
  `normalised.events.v1`, `ngsi-ld.entities.v1` and the three `*.dlq.v1` topics (6 partitions)
  with an admin client or a topic-management tool. Per-processor ACLs are a decision still to make.
- **Consumer lag metrics.** The JMX and node exporters are on, but `kafka_consumergroup_lag`
  still needs a kafka-exporter (O11). KEDA reads lag from Kafka directly and is unaffected.
- **KEDA auth.** The ScaledObject template uses SASL/SCRAM in trigger metadata; IAM auth
  would need a different setup.
- **Sizing, multi-region, cost.** All defaults are guesses.
- **Checkov.** `prod-release.yaml` scans `terraform/aws` recursively, so this folder is
  scanned too. Findings are possible and should be reviewed, not suppressed blindly.

## Alternative

If the client does not use MSK, a Strimzi broker in the cluster is the other option:
see `k8s/strimzi-draft/` and `docs/kafka-options.md`.
