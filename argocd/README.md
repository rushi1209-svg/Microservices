# Argo CD applications

One `Application` per file. The numeric prefix is the suggested apply order.

| File | Application | Namespace |
|---|---|---|
| 01-03 | `microservices-dev` / `-stage` / `-prod` | dev / stage / prod |
| 04-05 | `monitoring-stack`, `monitoring-config` | monitoring |
| 06 | `database` | database |
| 07-08 | `argo-rollouts`, `rollouts-config` | argo-rollouts |
| 09 | `gateway-api-crds` | kube-system |
| 10-11 | `kong`, `kong-config` | kong |
| 14, 16 | `external-secrets`, `external-secrets-config` | external-secrets |
| 15 | `aws-mock` | aws-mock |
| 17 | `superset` | superset |
| 18-21 | processors (normaliser, raw-archiver, ngsi-ld-mapper, history-writer) | dev |
| 22 | `keda` | keda |

Install the CRDs and operators (09, 07, 14, 22) before the apps that use them.
`github-repo-secret.yaml` is git-ignored: create it locally with your repository credentials.
