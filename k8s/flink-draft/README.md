# Flink job example (DRAFT, not applied)

`flinkdeployment-example.yaml` shows the shape of a stateful Flink job on this platform:
state in S3, savepoint upgrades, Kafka credentials from a Secret. It is deployed by
`argocd/draft/flink-job-example.yaml` once the operator (`argocd/draft/flink-operator.yaml`) exists.

Flink is only worth it if a step needs windows, joins, de-duplication or exactly-once state.
The four current processors are stateless consumers scaled by KEDA, which is simpler.

Every `REPLACE_ME` must be filled in: the job image and jar do not exist in this repo, and
the S3 state bucket and its IAM role (EKS Pod Identity) are not in Terraform yet.
See `docs/drafts.md` for the list of drafts and what blocks each.
