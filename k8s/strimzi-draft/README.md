# Strimzi dev Kafka (DRAFT, not applied)

A Kafka broker inside the cluster, for Minikube and dev, set up to look like Amazon MSK
to the processors: TLS only, SASL/SCRAM-SHA-512, no auto-created topics. Nothing here is
tested, and nothing refers to it except `argocd/draft/`. See `docs/kafka-options.md`.

| File | What it is |
|---|---|
| `kafka-nodepool.yaml` | One combined controller+broker node (KRaft, no ZooKeeper) |
| `kafka.yaml` | The `events` cluster: SCRAM listener on 9093, ACL authorizer |
| `topics-pipeline.yaml` | `raw.events.v1`, `normalised.events.v1`, `ngsi-ld.entities.v1` |
| `topics-dlq.yaml` | The three `*.dlq.v1` topics |
| `kafkauser-processors.yaml` | SCRAM user `processors` with ACLs for the four consumer groups |

Install order: `argocd/draft/strimzi-operator.yaml`, then `argocd/draft/strimzi-kafka-dev.yaml`.

## Wiring the processors (values files)

```yaml
kafka:
  bootstrapServers: events-kafka-bootstrap.kafka.svc.cluster.local:9093
autoscaling:
  kafka:
    sasl: scram_sha512
    tls: enable
```

## Known gaps

- **Credentials path.** Strimzi writes the password to a Secret in the `kafka` namespace.
  The processor chart reads `username` and `password` from AWS Secrets Manager through
  External Secrets. Locally the value has to be copied into the Moto mock
  (`argocd/15-aws-mock.yaml`) under the processor's `remoteKey`.
- **Broker certificate.** TLS uses Strimzi's own CA (`events-cluster-ca-cert` Secret).
  The processor chart has no setting to trust a custom CA, so consumers cannot verify the
  broker yet. KEDA's trigger would need the same CA. This must be added to the chart before
  the dev Kafka can be used with TLS on.
- **Single node.** Replication factor 1 means no fault tolerance, unlike the MSK draft (3 brokers).
- **Cost of ownership.** You operate this broker: upgrades, disks and recovery are yours.
