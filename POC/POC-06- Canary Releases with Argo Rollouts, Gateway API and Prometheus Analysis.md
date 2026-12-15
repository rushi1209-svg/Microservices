# POC-06 — Canary Releases with Argo Rollouts, Gateway API and Prometheus Analysis

**Project:** Microservices
**Repository:** https://github.com/rushi1209-svg/Microservices.git
**Environment:** Windows 11, Docker Desktop, Minikube (Docker driver), Kubernetes, Argo CD, Helm
**Document date:** 15 December 2026

---

## 1. Summary

POC-06 adds progressive delivery to production. In prod the shared Helm chart renders an Argo Rollouts `Rollout` instead of a plain `Deployment` (switched by `rollout.enabled`). A release moves 10 % → 50 % → 100 %, pausing at each step while an `AnalysisTemplate` queries Prometheus. Traffic is split by a weighted Gateway API `HTTPRoute` that Kong serves. If a check fails, Argo Rollouts aborts and returns all traffic to the stable version.

**State at the time of writing**

- Gateway API CRDs, Kong, and the Argo Rollouts controller (with the Gateway API plugin) are installed through Argo CD; all Applications are `Synced` and `Healthy`.
- Prod (`user-service`, `order-service`) runs as Rollouts, `Healthy`, reachable through Kong (`/users`, `/orders` return 200). `order-service` is ClusterIP, so Kong is its only entry point.
- The chart was linted and rendered with Helm (run through Docker); the render passed a server-side dry-run against the cluster.
- Automatic abort and rollback were verified with a deliberately bad release, and a good release was verified to promote to 100 %, both in an isolated test namespace (Section 9).

**Not yet verified:** delivery of the abort email (the trigger fires, but the SMTP login is currently rejected, Section 9.4), the p95 latency check failing, and a release of the real `user-service` / `order-service` images.

## 2. Scope versus the repository

The repository contains two Express services (User, Order) with PostgreSQL. It has no NestJS, Kafka consumers, WebSocket gateway, reconciler or scheduler. The HTTP canary is wired to the two real services. The Kafka, WebSocket and singleton patterns are provided as reusable templates for services that do not exist yet, and are untested.

## 3. Design

| Service type | How the canary receives traffic | Metrics checked | Implemented as |
|---|---|---|---|
| HTTP APIs behind Kong | Weighted `HTTPRoute` via the Argo Rollouts Gateway API plugin | 5xx ratio ≤ 1 %, p95 latency < 300 ms (Kong metrics) | `http-canary`, wired to user/order services |
| Kafka consumers | Canary pods join the same consumer group | Error rate, DLQ rate, consumer lag, event-to-map p95 ≤ 5 s | `kafka-consumer-canary` (template only; metric names are placeholders) |
| WebSocket gateway | New pods take new connections; old ones drain | Connection errors, delivery latency | `websocket-canary` (template only; metric names are placeholders) |
| Singletons | Recreate strategy | Post-deploy Prometheus check | `singletons:` values list plus an Argo CD PostSync Job (empty) |

Each canary step runs `setWeight`, a pause (`rollout.pauseDuration`, default 1 m), then an analysis. Each metric samples every 30 s, four times, with `failureLimit: 1`. Kafka/WebSocket metrics are scoped to canary pods with the `rollouts-pod-template-hash` label. Conditions treat NaN (no canary traffic yet) as not failing, and ratios default to 0 when there is no traffic.

## 4. Manifests, in the order they are applied

**Layer 0 — GitOps wiring**

| File | Purpose |
|---|---|
| `argocd/03-microservices-prod.yaml` | Argo CD Application for prod. Tracks the **`production`** branch with automated sync and renders `helm/microservices` with `values-03-prod.yaml`. |

**Layer 1 — Platform (applied once, cluster-wide)**

| Order | File | Purpose |
|---|---|---|
| 1 | `argocd/09-gateway-api-crds.yaml` | Gateway API standard CRDs, v1.3.0 (kept within what Kong's controller supports). |
| 2 | `argocd/10-kong.yaml` | Kong `ingress` chart 0.24.0: controller plus gateway proxy (NodePort for Minikube), ingress class `kong`, and a ServiceMonitor so Prometheus scrapes Kong. |
| 3 | `argocd/11-kong-config.yaml` → `kong-config/` | `gateway.yaml`: `GatewayClass` and the `Gateway` named `kong`. `prometheus-plugin.yaml`: global Kong Prometheus plugin (per-route status-code and latency metrics). |
| 4 | `argocd/07-argo-rollouts.yaml` | Argo Rollouts chart 2.44.1, Gateway API traffic plugin v0.18.0, abort-email notification, and a 240 s liveness-probe delay (Section 9.3). |
| 5 | `argocd/08-rollouts-config.yaml` → `rollouts/gatewayapi-rbac.yaml` | ClusterRole and binding so the plugin can edit HTTPRoutes. |

**Layer 2 — Per-service resources (Helm chart, rendered when `rollout.enabled: true`)**

| File | Purpose |
|---|---|
| `helm/microservices/templates/workloads.yaml` | Per service: a `Rollout` (or a plain `Deployment` when disabled), a `-canary` Service, and a weighted `HTTPRoute` (stable 100 / canary 0 at rest). Also singleton Deployments with PostSync checks. |
| `helm/microservices/templates/analysis-templates.yaml` | The three `AnalysisTemplate`s. |
| `helm/microservices/templates/_helpers.tpl` | Shared analysis argument set and the database env block. |
| `helm/microservices/values.yaml`, `values-03-prod.yaml` | `rollout.*` and `singletons` settings. Prod sets `rollout.enabled: true` and makes `order-service` ClusterIP. |

The old `user-deployment.yaml` and `order-deployment.yaml` were removed. Dev and stage still render the same plain Deployments.

**Reference and test files (not synced by Argo CD)**

| File | Purpose |
|---|---|
| `k8s/canary/` | Plain-YAML equivalent of the prod canary resources, for reading or manual `kubectl apply`. Do not apply alongside the Application for the same names. |
| `k8s/canary-test/` | Isolated test app (nginx returning a configurable HTTP status) used in Section 9. |
| `secrets-templates/README.md` | Documents the notification Secret. |
| `.vscode/settings.json` | Tells the editor the chart templates are Helm, so its YAML checker does not report false errors. |

## 5. Runtime flow

```
 DEPLOY TIME
  New image tag merged into `production`
        │
        ▼
  Argo CD (microservices-prod) renders the chart, applies the Rollout
        │
        ▼
  Argo Rollouts sees a changed pod template and starts a canary
  (new ReplicaSet = canary, old = stable)

 EACH STEP (10 % → 50 % → 100 %)
  1. setWeight N: Rollouts → Gateway API plugin edits the HTTPRoute
        stable = 100-N          canary = N
  2. pause while traffic flows

        Client ─► Kong proxy ─► HTTPRoute ─┬─► stable Service ─► old pods
                      │                    └─► canary Service ─► new pods
                      ▼
                 Prometheus  (scrapes Kong through the ServiceMonitor)

  3. analysis (http-canary): 5xx ratio ≤ 1 %, p95 < 300 ms, sampled 4 × 30 s
        ├── pass ──► next step; at 100 % the canary becomes the new stable
        └── fail ──► ABORT: weights reset to stable 100 / canary 0,
                     canary pods scaled down, stable pods were never stopped,
                     trigger "on-rollout-aborted" (email, optional)
```

Argo CD owns the manifests, and Argo Rollouts owns the traffic weights while a rollout runs. The weights in Git are always 100/0.

## 6. How prod was switched over

Prod does **not** track `main`: the live `microservices-prod` Application tracks the `production` branch, which receives changes through reviewed pull requests. Merging `main` into `production` would also have downgraded the prod image tags, pointed the prod Application at `main` and removed its automated sync. A narrow branch, **`enable-rollouts-prod`**, was therefore built from `production` containing only the chart changes (templates, `values.yaml`) and `rollout.enabled: true` plus `order-service` as ClusterIP in `values-03-prod.yaml`. After it was merged, prod synced to Rollouts and both services reported `Healthy` with 3/3 replicas; downtime during the switch was not measured.

`argocd/02` and `argocd/03` on `main` were aligned with the `production` branch versions so the repository no longer disagrees with the cluster.

Prerequisites had to exist before the switch, otherwise the prod sync would have failed on unknown kinds (`Rollout`, `HTTPRoute`, `AnalysisTemplate`): Gateway API CRDs and Kong first, then the Rollouts controller and its RBAC, then the `rollout.enabled` flag.

## 7. Verification of the chart

- `helm lint` passed for the prod, dev and stage values (Helm run through Docker because `helm.exe` was blocked on the workstation).
- Prod render: 2 Rollouts, 2 HTTPRoutes, 3 AnalysisTemplates, 4 Services. Dev and stage render only Deployments and Services.
- `helm template ... | kubectl apply --dry-run=server -f -` accepted all 11 prod resources.

## 8. Findings that changed the design

1. **Metric label.** Prometheus renames Kong's own `service` label to `exported_service` (it collides with the scrape target's label). The queries use `exported_service`.
2. **Route-level metrics.** Kong names services per route rule (`httproute.<ns>.<route>.<rule>`), not per backend, so stable and canary metrics are combined. A canary that fails everything at 10 % weight still lifts the route's 5xx ratio to about 10 %, well above the 1 % limit, but the signal is weaker than a per-canary one.
3. **Empty results.** A ratio divided by an empty vector returns no result, which Argo Rollouts treats as an error, so an idle canary could abort a healthy release. Numerators and denominators now default to 0 (`or vector(0)`, `clamp_min`), checked against live Prometheus.
4. **Plugin config shape.** `controller.trafficRouterPlugins` in the chart values must be a plain list. A nested key crashed the controller at start-up.
5. **Liveness probe.** The Gateway API plugin is downloaded at controller start-up (up to about 1m45s here) and the health endpoint opens only afterwards, so the default liveness probe killed the pods repeatedly (exit 137). The initial delay is now 240 s. Restart the controller by deleting its pods, not with `kubectl rollout restart`, which Argo CD's self-heal reverts.
6. **Kong controller naming.** The chart and `ingressClass: kong` carry the word "ingress", but the controller is what implements Gateway API for Kong, so it is required for the `HTTPRoute`s used here. The class and the `kubernetes.io/ingress.class` annotation on the plugin only make the controller pick up Kong's own plugin objects. Whether Kong has an official replacement for this controller was not checked.

## 9. Execution results

### 9.1 Installation
All Applications (`gateway-api-crds`, `kong`, `kong-config`, `argo-rollouts`, `rollouts-config`, `microservices-prod`) are `Synced` and `Healthy`.

### 9.2 Prod through Kong
A temporary route confirmed Kong routes to both prod services and that Prometheus scrapes Kong. After the merge, both prod Rollouts were `Healthy` with HTTPRoutes at stable 100 / canary 0, and `/users` and `/orders` returned live data through Kong.

### 9.3 Canary and rollback tests
Run in an isolated namespace (`canary-test`, manifests in `k8s/canary-test/`) with an nginx app whose HTTP status comes from an env variable, steady traffic through Kong, the same analysis queries as prod, and 20 s pauses.

| Release | Result |
|---|---|
| Bad (HTTP 500) | Aborted automatically at the 10 % step. `http-5xx-ratio` failed (`failed (2) > failureLimit (1)`), the Rollout reported `RolloutAborted`, weights returned to 100/0, and stable kept returning 200. Repeated three times. |
| Good (HTTP 200) | Promoted 10 % → 50 % → 100 %; every AnalysisRun `Successful`; Rollout `Healthy`. |

### 9.4 Abort email
The Secret `argo-rollouts-notification-secret` (`email-username`, `email-password`) was created and the controller restarted. On abort the `on-rollout-aborted` trigger fires and the controller attempts the send, but Gmail returns `535 5.7.8 Username and Password not accepted`: Gmail SMTP requires an App Password, and the Secret still holds a normal account password. Delivery has not been confirmed. Credentials must never be committed; the Secret is created out of band (`secrets-templates/README.md`).

## 10. Remaining items

1. Replace the SMTP password in the Secret with a Gmail App Password (delete and recreate the Secret, then delete the controller pods), set `rollout.notifyEmail` on the `production` branch, replace the placeholder `prometheus.local` host in the notification template in `argocd/07-argo-rollouts.yaml`, and rerun a bad release to confirm delivery. The email is optional: the canary, analysis and rollback work without it.
2. Force a slow release to confirm the p95 latency check fails.
3. Promote a real new image for `user-service` / `order-service` through `production` and watch it with `kubectl argo rollouts get rollout user-service -n prod -w`.
4. Replace the placeholder Kafka and WebSocket metric names when those services exist.
5. The `canary-test` namespace may still be running; remove it with `kubectl delete ns canary-test`. The manifests stay in `k8s/canary-test/`.
