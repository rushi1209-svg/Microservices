# Canary manifests (plain YAML)

Standalone equivalent of what the Helm chart renders with `rollout.enabled: true`.
Not synced by Argo CD; for reading or manual `kubectl apply`. Do not apply
alongside `microservices-prod` for the same names, they would fight over ownership.

Apply order (CRDs first):
1. Gateway API CRDs and Kong (with the Prometheus plugin), Gateway `kong` in ns `kong`.
2. `argocd/07-argo-rollouts.yaml` and `argocd/08-rollouts-config.yaml`.
3. `kubectl apply -f analysis-http-canary.yaml`
4. `kubectl apply -f user-service.yaml -f order-service.yaml`

Before step 4, delete the existing Deployments with the same names (or use a
different name) so a Rollout and Deployment do not both own the pods.
Kafka consumer and WebSocket analysis templates: see
`helm/microservices/templates/analysis-templates.yaml`.
