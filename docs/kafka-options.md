# Kafka options: Amazon MSK, Strimzi, or both

The processors (POC-10) only need a Kafka address and a SCRAM login. This page compares the
two ways to provide that, and says what is and is not decided. Nothing here is applied.

**Status:** no Kafka is chosen yet. The processor values still hold the placeholder
`kafka.kafka.svc.cluster.local:9092` (POC-10 open items O1, O2). Nothing in the repo named
MSK, Strimzi or Flink before the drafts listed in `docs/drafts.md`.

## Comparison

| | Strimzi (in the cluster) | Amazon MSK |
|---|---|---|
| Who runs the brokers | You, with the operator | AWS |
| Provisioned with | Argo CD and YAML | Terraform, console or CLI (Argo CD cannot create AWS resources) |
| Runs on Minikube | Yes | No |
| Authentication | SCRAM, mTLS, OAuth, PLAIN | SCRAM, IAM, mTLS. No SASL/PLAIN |
| Upgrades and patching | Operator-driven; you schedule and watch | AWS-managed |
| Topics and users | `KafkaTopic` and `KafkaUser` resources in Git | Admin client or a tool; not Kubernetes objects |
| Cost | Node and disk cost, plus your time | MSK fee, much less operational work |

## Can both be used?

Yes. They are both Kafka, so clients only see a bootstrap address.

1. **Different brokers per environment (recommended if both are wanted).** Strimzi on Minikube and
   dev, MSK for stage and prod. Only `kafka.bootstrapServers` and the credentials key change
   per values file.
2. **MSK as the main cluster with Strimzi tooling.** Strimzi can run Kafka Connect and
   MirrorMaker 2 against an MSK cluster, for example to replicate topics for disaster recovery.
3. **Both at once in one environment.** Only as a temporary migration, with MirrorMaker 2
   copying topics. It doubles the operational work.

## If you mix them

- Use SCRAM-SHA-512 over TLS in both, or auth problems only show up in the MSK environment.
- Keep Kafka versions and the replication and `min.insync.replicas` settings close.
- Topic management differs, so a topic added in dev as a `KafkaTopic` must also be created on MSK.
- KEDA stays on SASL/SCRAM with TLS in both; IAM authentication on MSK would break that parity.

## Where the drafts are

- MSK: `terraform/aws/msk-draft/`
- Strimzi: `k8s/strimzi-draft/` and `argocd/draft/strimzi-*.yaml`
- Flink (only if a job needs state): `k8s/flink-draft/` and `argocd/draft/flink-*.yaml`
