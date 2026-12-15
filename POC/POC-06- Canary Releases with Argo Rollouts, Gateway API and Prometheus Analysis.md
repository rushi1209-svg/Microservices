# POC-06 — Canary Releases with Argo Rollouts, Gateway API and Prometheus Analysis

**Project:** Microservices
**Repository:** https://github.com/rushi1209-svg/Microservices.git
**Document date:** 15 December 2026

---

## 1. Summary

POC-06 adds progressive delivery to production. In prod the shared Helm chart renders an Argo Rollouts `Rollout` instead of a plain `Deployment` (switched by `rollout.enabled`). A release moves 10 % → 50 % → 100 %, pausing at each step while an `AnalysisTemplate` queries Prometheus. If a check fails, Argo Rollouts aborts and returns all traffic to the stable version, and an email notification links to the failing metric.

**Status of verification.** The authoring machine could not run Helm (helm.exe was blocked by an Application Control policy), so the chart was first checked on a second machine. The user reported that `helm lint` / render succeeded there; the exact commands, Helm version and output were not captured, and the rendered manifests were not reviewed in this session. Nothing has been applied to a cluster, so the Kubernetes/CRD schema validation, the Argo Rollouts controller, the Gateway API plugin and the Prometheus queries are still unverified. The pinned `argo-rollouts` chart version (`2.39.5`) and Gateway API plugin release (`v0.5.0`) were also not checked against their registries.

## 2. Scope versus the repository

The repository contains two Express services (User, Order) with PostgreSQL. It has no NestJS/Kong, Kafka consumers, WebSocket gateway, reconciler or scheduler. The HTTP path is wired to the two real services; the Kafka, WebSocket and singleton patterns are provided as reusable templates for services that do not exist yet.

## 3. Design

| Service type | How the canary receives traffic | Metrics checked | Implemented as |
|---|---|---|---|
| HTTP APIs behind Kong | Weighted `HTTPRoute` via the Argo Rollouts Gateway API plugin | 5xx ratio ≤ 1 %, p95 latency < 300 ms (Kong metrics) | `http-canary`, wired to user/order services |
| Kafka consumers | Canary pods join the same consumer group | Error rate, DLQ rate, consumer lag, event-to-map p95 ≤ 5 s | `kafka-consumer-canary` (template only) |
| WebSocket gateway | New pods take new connections; old ones drain | Connection errors, delivery latency | `websocket-canary` (template only) |
| Singletons | Recreate strategy | Post-deploy Prometheus check | `singletons:` values list + Argo CD PostSync Job (empty) |

Each canary step runs `setWeight`, a pause (`rollout.pauseDuration`, default 1 m), then an analysis. Each metric samples every 30 s, four times, with `failureLimit: 1`. Kafka/WebSocket metrics are scoped to canary pods with the `rollouts-pod-template-hash` label. Latency/ratio conditions treat NaN (no canary traffic yet) as not failing.

## 4. Files

| File | Purpose |
|---|---|
| `helm/microservices/templates/workloads.yaml` | Deployment or Rollout per service; `-canary` Service and weighted `HTTPRoute` in rollout mode; singleton Deployments and PostSync checks |
| `helm/microservices/templates/analysis-templates.yaml` | The three `AnalysisTemplate`s |
| `helm/microservices/templates/_helpers.tpl` | Shared analysis argument set |
| `helm/microservices/values.yaml`, `values-03-prod.yaml` | `rollout.*` and `singletons` settings; prod sets `rollout.enabled: true` |
| `argocd/07-argo-rollouts.yaml` | Argo Rollouts controller, Gateway API plugin, abort email notification |
| `argocd/08-rollouts-config.yaml`, `rollouts/gatewayapi-rbac.yaml` | RBAC so the plugin can edit HTTPRoutes |

The old `user-deployment.yaml` and `order-deployment.yaml` were removed; dev and stage still render the same plain Deployments.

## 5. Prerequisites not in the repository

1. Gateway API CRDs and Kong, with the Kong Prometheus plugin enabled and a Gateway named `kong` in namespace `kong` (`rollout.gateway`).
2. Secret `argo-rollouts-notification-secret` with `email-username` and `email-password`.
3. `rollout.notifyEmail` set (empty by default) and the placeholder `prometheus.local` host in the notification replaced.
4. Real metric names for the Kafka/WebSocket templates (current names are placeholders).
5. The Express apps expose no metrics, so HTTP checks rely on Kong's `kong_http_requests_total` and `kong_request_latency_ms_bucket`; the Kong service label is `exported_service="httproute.<namespace>.<route>.0"` (route-level: Kong does not split metrics per backend, so stable and canary are combined; at 10 % weight a failing canary still breaches the thresholds).

## 6. Verification plan

1. ~~`helm lint` and `helm template` for prod and dev~~ — reported passing on a second machine (see Section 1). Still to confirm: dev renders no Rollout/HTTPRoute, and a server-side dry-run (`helm template ... | kubectl apply --dry-run=server -f -`) against a cluster with the Argo Rollouts and Gateway API CRDs.
2. Apply `argocd/07` and `08`; confirm the controller runs and loads the plugin.
3. Promote a new image tag to `production`; watch `kubectl argo rollouts get rollout user-service -n prod -w` step through 10/50/100.
4. Force a failure (e.g. an image returning 5xx); confirm the AnalysisRun fails, the Rollout aborts, HTTPRoute weights return to 100/0, and the email arrives.
5. Confirm a healthy release completes at 100 % without manual action.

## 7. Rollout ordering and current state

Prod auto-syncs from `main`, so `rollout.enabled: true` must not be set before the Rollout, HTTPRoute and AnalysisTemplate CRDs exist; the sync would fail on unknown kinds. `rollout.enabled` is therefore `false` in `values-03-prod.yaml` and prod renders plain Deployments.

Enable it in this order:
1. Install the Gateway API CRDs and Kong (Prometheus plugin enabled).
2. Apply `argocd/07-argo-rollouts.yaml` and `argocd/08-rollouts-config.yaml`; create the notification Secret.
3. Set `rollout.enabled: true` in `values-03-prod.yaml` and push.

Plain-YAML equivalents of the prod canary resources are in `k8s/canary/` (not synced by Argo CD).

## 8. Execution results (15 December 2026)

Installed through Argo CD: Gateway API CRDs v1.3.0 (`argocd/09`), Kong via the `ingress` chart 0.24.0 (`10`), Kong config (`11`), and Argo Rollouts chart 2.44.1 with the Gateway API plugin v0.18.0 (`07`, `08`). Linted and rendered with `helm` run through Docker; `kubectl apply --dry-run=server` accepted all 11 prod resources. The `enable-rollouts-prod` branch (chart plus `rollout.enabled: true`, prod image tags untouched) was merged into `production`; `microservices-prod` synced to Rollouts, both `Healthy`, with `/users` and `/orders` returning 200 through Kong. `order-service` became ClusterIP so Kong is its only entry point.

Findings that changed the design:
- Prometheus renames Kong's `service` label to `exported_service`; queries use `exported_service`.
- Kong names services per route rule (`httproute.<ns>.<route>.<rule>`), not per backend, so the analysis measures the whole route (stable plus canary).
- A ratio divided by an empty vector returns no result, which Argo treats as an error. Denominators default to 0 via `or vector(0)` and `clamp_min`.

Test in an isolated namespace (`canary-test`, manifests in `k8s/canary-test/`), nginx returning a configurable status, steady traffic through Kong:
- **Bad release (HTTP 500):** aborted automatically after the 10 % step. `http-5xx-ratio` failed (`failed (2) > failureLimit (1)`), the Rollout reported `RolloutAborted`, weights returned to 100/0, and stable kept returning 200.
- **Good release (HTTP 200):** promoted 10 % -> 50 % -> 100 %; every AnalysisRun `Successful`; Rollout `Healthy`.

Not tested: the abort email (the `argo-rollouts-notification-secret` Secret does not exist yet), the p95 latency check failing, and a release of the real `user-service` / `order-service` images. The test namespace was deleted afterwards.
