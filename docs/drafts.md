# Draft manifests (not applied)

Everything below is an unvalidated draft written without a real AWS account or cluster.
None of it is referenced by the numbered `argocd/NN-*.yaml` files, so nothing deploys it.

| Draft | Location | Depends on | Blocked by |
|---|---|---|---|
| Amazon MSK cluster (Terraform) | `terraform/aws/msk-draft/` | AWS account, VPC, EKS security group | Client confirms MSK (O1, O2) |
| Strimzi dev Kafka | `k8s/strimzi-draft/`, `argocd/draft/strimzi-*.yaml` | Strimzi operator | Chart cannot trust a custom broker CA yet |
| Flink operator | `argocd/draft/flink-operator.yaml` | cert-manager (for the webhook, currently off) | A job that needs state |
| Flink job example | `k8s/flink-draft/`, `argocd/draft/flink-job-example.yaml` | Flink operator, S3 state bucket, a job image | Job image and jar do not exist |

Related: `docs/kafka-options.md` (MSK vs Strimzi), `docs/diagrams/` (diagrams explained).

## To adopt a draft

1. Resolve its blocker above.
2. Move any `argocd/draft/*.yaml` to the next free number, for example `argocd/23-...yaml`.
3. Remove the DRAFT header, fill every `REPLACE_ME`, and add a CI check so it stays valid.
