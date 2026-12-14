# POC-05 — Monitoring and Alerting with Prometheus, Alertmanager and Grafana

**Complete implementation and execution record**  
**Project:** Microservices  
**Repository:** https://github.com/rushi1209-svg/Microservices.git  
**Implementation environment:** Windows 11, Git Bash and PowerShell, Docker Desktop, Minikube, Kubernetes, ArgoCD and Helm  
**Document date:** 14 December 2026

---

## 1. Executive summary

POC-5 adds an observability layer to the GitOps platform built in POC-1 to POC-4. The completed implementation includes Prometheus scraping the ArgoCD components, a set of ArgoCD alert rules, Alertmanager sending email notifications through an SMTP receiver, Grafana with provisioned data sources and dashboards, and an ArgoCD dashboard delivered as a ConfigMap. All monitoring configuration is stored in Git and reconciled by ArgoCD, except the credentials, which are kept in Kubernetes Secrets created outside Git.

The final observed state recorded during this work was:

- The `monitoring-stack` Application (`kube-prometheus-stack` chart `95.0.0`) and the new `monitoring-config` Application were `Synced` and `Healthy`, together with the four microservice Applications.
- Prometheus scraped four ArgoCD targets (application-controller, server, repo-server, applicationset-controller) and returned `argocd_app_info` for every Application.
- Four ArgoCD alert rules were loaded in Prometheus: `ArgoCDAppOutOfSync`, `ArgoCDAppNotHealthy`, `ArgoCDSyncFailed` and `ArgoCDComponentDown`.
- Alertmanager loaded the SMTP configuration from a Secret. A test alert was accepted (HTTP 200), and Alertmanager reported email notifications sent with zero failures in every error category.
- Grafana `13.4.0` reported a healthy database, two data sources (Prometheus and Alertmanager) and 29 dashboards, including an `ArgoCD` dashboard.
- A final `kubectl get pods -A` showed every pod `Running` or `Completed`.

This document distinguishes executed and observed work from items that still require a separate check. In particular, receipt of the test email in a mailbox was not observable from the workstation and is listed as a verification item. The cause of an ApplicationSet controller crash loop discovered during the work was not diagnosed in this session, and is recorded as reported by the user.

## 2. Scope and objectives

The POC-5 objectives were to:

1. Review the complete project (services, Dockerfiles, Helm chart, CI workflow, ArgoCD applications) and record recommended improvements.
2. Collect metrics from ArgoCD with Prometheus using `ServiceMonitor` resources.
3. Define alert rules for ArgoCD application health, sync state and component availability.
4. Deliver alerts by email through Alertmanager without storing credentials in Git.
5. Enable Grafana with provisioned data sources and an ArgoCD dashboard.
6. Deploy all monitoring configuration through ArgoCD from the `main` branch.
7. Verify scraping, rule loading, notification delivery and dashboard availability against the running cluster.
8. Record the problems encountered and the recovery steps performed.

## 3. Project inventory and environment

### 3.1 Repository and cluster

| Item | Value |
|---|---|
| Git repository | `https://github.com/rushi1209-svg/Microservices.git` |
| Local project root | `C:\Users\emplo\OneDrive\Desktop\Microservices` |
| Integration branch | `main` |
| Production GitOps branch | `production` |
| Kubernetes | Minikube (Docker driver), single node, Kubernetes `v1.37.0` |
| kubectl client | `v1.36.1` |
| Ingress controller | `ingress-nginx` |
| ArgoCD namespace | `argocd` |
| Monitoring namespace | `monitoring` |
| Monitoring chart | `kube-prometheus-stack` `95.0.0` from `https://prometheus-community.github.io/helm-charts` |

The existence of chart version `95.0.0` was confirmed against the Helm repository index before use.

### 3.2 Monitoring-related repository layout

Files added to `main` during POC-5:

```text
argocd/
  04-monitoring-prometheus.yaml      # Application: kube-prometheus-stack (Helm)
  05-monitoring-config.yaml          # Application: syncs the monitoring/ folder
monitoring/
  argocd-servicemonitors.yaml        # 4 ServiceMonitors for ArgoCD components
  argocd-alerts.yaml                 # PrometheusRule with 4 alerts
  argocd-dashboard.yaml              # ConfigMap holding the ArgoCD Grafana dashboard
secrets-templates/
  alertmanager.yaml.example          # Alertmanager config template (placeholders only)
  README.md                          # Commands to create the Secrets
.gitignore                           # now also ignores alertmanager.yaml
```

### 3.3 Components and roles

| Component | Role |
|---|---|
| Prometheus | Scrapes metrics and evaluates alert rules |
| Prometheus Operator | Turns `ServiceMonitor` and `PrometheusRule` objects into Prometheus configuration |
| Alertmanager | Groups alerts and sends notifications (email receiver) |
| Grafana | Dashboards, with Prometheus and Alertmanager data sources |
| kube-state-metrics and node-exporter | Kubernetes object and node metrics |
| `monitoring-stack` Application | Installs the chart |
| `monitoring-config` Application | Deploys the ServiceMonitors, alert rules and dashboard from `monitoring/` |

## 4. Architecture and data flow

```text
ArgoCD components (namespace argocd)
  argocd-metrics, argocd-server-metrics,
  argocd-repo-server, argocd-applicationset-controller
            |   scraped every 30s through ServiceMonitors
            v
Prometheus (namespace monitoring)
  - evaluates PrometheusRule argocd-alerts
            |                          |
            v                          v
Alertmanager                      Grafana
  - groups by alertname, namespace   - Prometheus data source
  - email receiver (SMTP Secret)     - Alertmanager data source
  - noise routed to "null"           - ArgoCD dashboard (ConfigMap + sidecar)
```

**GitOps principle for monitoring:** definitions (ServiceMonitors, rules, dashboard, chart values) live in Git. Credentials are the exception and are created once in the cluster as Secrets; the repository holds only a template with placeholders.

## 5. Project review performed before the changes

The full set of repository files (services, Dockerfiles, Helm chart, workflow, ArgoCD manifests, k8s manifests, POC documents) was reviewed. The findings below were recorded; **only the monitoring items in this list were implemented in POC-5**. The user asked that the existing files be kept as they were.

| Area | Finding | Status |
|---|---|---|
| Monitoring | ServiceMonitors were not deployed by any Application; two duplicate copies existed; Grafana was disabled | Implemented (Sections 6 to 10) |
| Dockerfiles | Node 18 base image (end of life) while CI used Node 22; `npm install` instead of `npm ci`; no `.dockerignore`; container runs as root | Not changed |
| Helm chart | No probes, resource limits or security context; unused `_helpers.tpl`; stale tag and `pullPolicy: Always` in `values.yaml` | Not changed |
| CI workflow | Tests ran only on pushes to `main`; `latest` tag still pushed; write permission granted workflow-wide; duplicated tag-update script | Not changed |
| Repository clutter | `k8s/` raw manifests, `argocd/application.yaml` and `argocd/update-repo.json` duplicate or conflict with the Helm flow | Not changed |
| Application metrics | The two services expose no `/health` or `/metrics` endpoints | Not changed |

## 6. ServiceMonitors for ArgoCD

### 6.1 Consolidation

Two files with different content had been created, `argocd/monitoring/argocd-servicemonitors.yaml` and `monitoring/argocd-servicemonitors.yaml`. They were merged into one file, `monitoring/argocd-servicemonitors.yaml`, and the duplicate was removed.

### 6.2 Definition

One `ServiceMonitor` per ArgoCD component, in namespace `monitoring`, selecting Services in namespace `argocd`:

| ServiceMonitor | Selected Service label (`app.kubernetes.io/name`) |
|---|---|
| `argocd-application-controller` | `argocd-metrics` |
| `argocd-server` | `argocd-server-metrics` |
| `argocd-repo-server` | `argocd-repo-server` |
| `argocd-applicationset-controller` | `argocd-applicationset-controller` |

Each monitor scrapes the port named `metrics`, path `/metrics`, every `30s`.

Before relying on the definitions, the live ArgoCD Services were inspected. The labels and the `metrics` port names matched the selectors.

### 6.3 Why Prometheus selects these monitors

The existing `04-monitoring-prometheus.yaml` already set `serviceMonitorSelectorNilUsesHelmValues: false` and `serviceMonitorNamespaceSelector: {}`, so Prometheus selects ServiceMonitors from all namespaces without a special label.

## 7. Deploying the monitoring configuration through ArgoCD

### 7.1 The `monitoring-config` Application

`argocd/05-monitoring-config.yaml` creates an Application that syncs the `monitoring/` folder of `main` into namespace `monitoring`:

```yaml
spec:
  source:
    repoURL: https://github.com/rushi1209-svg/Microservices.git
    targetRevision: main
    path: monitoring
  destination:
    server: https://kubernetes.default.svc
    namespace: monitoring
  syncPolicy:
    automated:
      prune: true
      selfHeal: true
    syncOptions:
      - CreateNamespace=true
      - SkipDryRunOnMissingResource=true
      - ServerSideApply=true
    retry:
      limit: 5
      backoff: { duration: 30s, factor: 2, maxDuration: 5m }
```

`SkipDryRunOnMissingResource=true` lets the first sync succeed even if the Prometheus Operator CRDs were not yet installed by `monitoring-stack`. `ServerSideApply=true` was added with the dashboard ConfigMap (Section 10), which is about 130 KB and close to the limit of the default client-side apply annotation.

### 7.2 First apply and expected failure

Both Applications were applied:

```bash
kubectl apply -f argocd/04-monitoring-prometheus.yaml -f argocd/05-monitoring-config.yaml
```

Result: `monitoring-stack` was reported `unchanged` (it already existed and was healthy) and `monitoring-config` was `created`. `monitoring-config` showed sync status `Unknown` with the condition:

```text
Failed to load target state: ... monitoring: app path does not exist
```

This was expected: ArgoCD reads from GitHub `main`, and the `monitoring/` folder had not been pushed.

### 7.3 Push to `main` and sync

The monitoring files were committed on a branch created from `origin/main` and pushed to `main` as a fast-forward (commit `33c8305`). After a hard refresh of the Application, `monitoring-config` became `Synced` and `Healthy`. The cluster then listed the four ServiceMonitors (three already existed from an earlier manual apply and were adopted) and the new `PrometheusRule`.

## 8. Alert rules

`monitoring/argocd-alerts.yaml` defines a `PrometheusRule` named `argocd-alerts`:

| Alert | Expression (summary) | For | Severity |
|---|---|---|---|
| `ArgoCDAppOutOfSync` | `argocd_app_info{sync_status="OutOfSync"} == 1` | 15m | warning |
| `ArgoCDAppNotHealthy` | `argocd_app_info{health_status=~"Degraded\|Missing"} == 1` | 10m | critical |
| `ArgoCDSyncFailed` | `increase(argocd_app_sync_total{phase=~"Error\|Failed"}[10m]) > 0` | none | warning |
| `ArgoCDComponentDown` | `up{namespace="argocd"} == 0` | 5m | critical |

### 8.1 Verification of the metrics

Prometheus was reached through a temporary port-forward and queried through its HTTP API:

- `up{namespace="argocd"}` returned `1` for the repo-server, application-controller, server-metrics and applicationset-controller targets.
- `argocd_app_info` returned all six Applications with `sync_status="Synced"` and `health_status="Healthy"`.

### 8.2 Issue: rules were not loaded

The rule group `argocd` did not appear in Prometheus. Inspection showed:

```text
Prometheus spec.ruleSelector = {"matchLabels":{"release":"monitoring"}}
PrometheusRule labels        = {"app.kubernetes.io/part-of":"observability"}
```

The chart selects only rules carrying `release: monitoring` (the existing `...NilUsesHelmValues: false` setting covers ServiceMonitors and PodMonitors, not rules). The label `release: monitoring` was added to the PrometheusRule and pushed (commit `4fe9871`). After the Application refreshed, all four alerts appeared in Prometheus.

## 9. Findings from the alerts: ApplicationSet controller crash loop

After the rules loaded, `ArgoCDComponentDown` moved to `pending`. The query `up{namespace="argocd"}==0` identified the `argocd-applicationset-controller` target. The pod was in `CrashLoopBackOff` (438 restarts over 10 days), and its last log lines were:

```text
failed to wait for applicationset caches to sync kind source: *v1alpha1.ApplicationSet:
timed out waiting for cache to be synced for kind source: *v1alpha1.ApplicationSet
```

This is a pre-existing fault, not caused by the monitoring change, and the new alert detected it. The user later reported the issue as resolved. A subsequent `kubectl get pods -n argocd` showed the pod `1/1 Running`. **The root cause and the remediation that was applied were not diagnosed or observed in this session.** The error pattern is typical of a missing or outdated ApplicationSet CRD, but that was not confirmed.

Other alerts observed firing were the always-on `Watchdog`, `TargetDown` and the Minikube-specific `KubeControllerManagerInstanceUnreachable`, `KubeSchedulerInstanceUnreachable` and etcd alerts (Minikube does not expose those components' metrics). These are handled in the Alertmanager routing (Section 11).

## 10. Grafana

### 10.1 Configuration in the Helm values

`argocd/04-monitoring-prometheus.yaml` now enables Grafana (final values):

```yaml
grafana:
  enabled: true
  admin:
    existingSecret: grafana-admin
    userKey: admin-user
    passwordKey: admin-password
  ingress:
    enabled: true
    ingressClassName: nginx
    hosts:
      - grafana.local
    path: /
  persistence:
    enabled: true
    size: 1Gi
  env:
    GF_PLUGINS_PREINSTALL_DISABLED: "true"
  resources:
    requests: { cpu: 100m, memory: 256Mi }
    limits:   { cpu: "1",  memory: 512Mi }
  livenessProbe:
    httpGet: { path: /api/health, port: 3000 }
    initialDelaySeconds: 120
    timeoutSeconds: 30
    failureThreshold: 10
  readinessProbe:
    httpGet: { path: /api/health, port: 3000 }
    initialDelaySeconds: 30
    periodSeconds: 10
```

The admin credentials come from the Secret `grafana-admin` so that no password is stored in Git.

### 10.2 Secret creation

```bash
kubectl -n monitoring create secret generic grafana-admin \
  --from-literal=admin-user=admin \
  --from-literal=admin-password='<password>'
```

A short, weak initial password was used for this local Minikube environment. **Change it before exposing Grafana beyond the workstation.**

### 10.3 Access

Grafana is exposed through the ingress host `grafana.local`. On Minikube with the Docker driver this needs a hosts-file entry (`127.0.0.1 grafana.local`) and `minikube tunnel`. During the work, access used a port-forward instead:

```bash
kubectl -n monitoring port-forward svc/monitoring-grafana 3000:80
```

### 10.4 ArgoCD dashboard

The chart does not include an ArgoCD dashboard, so none was visible at first. The official ArgoCD dashboard JSON (`examples/dashboard.json` from the `argoproj/argo-cd` repository) was downloaded, about 112 KB, and packaged as a ConfigMap in `monitoring/argocd-dashboard.yaml`:

```yaml
metadata:
  name: argocd-grafana-dashboard
  namespace: monitoring
  labels:
    grafana_dashboard: "1"
  annotations:
    grafana_folder: "Argo CD"
```

The Grafana sidecar watches ConfigMaps labelled `grafana_dashboard: "1"` (confirmed in the sidecar's `LABEL` and `LABEL_VALUE` environment variables) and loads them automatically. The dashboard uses a `$datasource` variable, so it works with the provisioned Prometheus data source. A server-side dry run of the ConfigMap succeeded before pushing (commit `27777eb`). A Grafana API search afterwards returned a dashboard titled `ArgoCD`.

## 11. Alertmanager email receiver

### 11.1 Approach

Alertmanager's full configuration, including the SMTP password, is kept in a Secret named `alertmanager-config` (key `alertmanager.yaml`), referenced from the Helm values:

```yaml
alertmanager:
  alertmanagerSpec:
    configSecret: alertmanager-config
```

The repository contains only `secrets-templates/alertmanager.yaml.example` with placeholders. `alertmanager.yaml` was added to `.gitignore` so a filled-in copy cannot be committed.

### 11.2 Configuration structure

| Section | Behaviour |
|---|---|
| `global` | SMTP host `smtp.gmail.com:587`, sender, login, app password, `smtp_require_tls: true` |
| `route` | Default receiver `email`; grouped by `alertname` and `namespace`; `group_wait 30s`, `group_interval 5m`, `repeat_interval 4h` |
| sub-route | `Watchdog`, `InfoInhibitor`, `KubeControllerManagerInstanceUnreachable`, `KubeSchedulerInstanceUnreachable` and `etcd.*` go to receiver `null` (discarded) |
| `receivers` | `null` (no destination) and `email` (`send_resolved: true`) |
| `inhibit_rules` | A critical alert suppresses a warning with the same `alertname` and `namespace` |

### 11.3 Credential handling

A Gmail app password was needed (a normal account password does not work with 2-step verification). It was entered into a local copy of the template, the Secret was created from that file, the local file was deleted, and the template was reset to placeholders. The repository was then searched for the password and the sender address, with no matches, before committing.

```bash
kubectl -n monitoring create secret generic alertmanager-config \
  --from-file=alertmanager.yaml=secrets-templates/alertmanager.yaml
```

Decoding the stored Secret confirmed it contained the expected SMTP host, sender and recipient.

**Security note:** the app password was pasted into a chat session during the work. Treat it as exposed: revoke it at the Google account's app-password page and create a new one. The Secret can then be replaced with `kubectl create secret ... --dry-run=client -o yaml | kubectl apply -f -`.

### 11.4 Order of operations

Both Secrets were created **before** the values change was pushed. With `configSecret` pointing to a missing Secret, the running Alertmanager pod would have failed to restart when ArgoCD synced.

### 11.5 Test alert

The running Alertmanager was reached through a port-forward:

1. The loaded configuration (`/api/v2/status`) showed the new SMTP host and recipient.
2. A `TestAlert` (severity `warning`, namespace `monitoring`) was posted to `/api/v2/alerts`, which returned HTTP 200.
3. After the `group_wait` period, Alertmanager's metrics showed `alertmanager_notifications_total{integration="email"} 2` and `0` for every `alertmanager_notifications_failed_total` reason (including `authError`, `serverError` and `requestError`).

The counter covers all email notifications and may include real alerts firing at the time, not only the test alert. **Delivery to the mailbox was not observed from the workstation.** Check the inbox and spam folder for a `TestAlert` message.

## 12. Cluster capacity incident

### 12.1 Symptoms

After Grafana was enabled, the cluster became slow:

- `kubectl` returned `net/http: TLS handshake timeout` at times.
- Liveness probes failed on the Prometheus Operator, kube-state-metrics, node-exporter and Alertmanager.
- Grafana started more than once and was killed by its liveness probe (container exit code 143).
- ArgoCD showed `Unknown` for `monitoring-stack` and `monitoring-config`, then `Degraded` for `monitoring-stack` after a restart.

### 12.2 Diagnosis

Kubernetes resource requests were low (about 18% of node capacity). The actual limit was the Minikube container itself:

```text
docker stats: minikube  cpu=198.68%  mem=3.441GiB / 3.906GiB
```

The container was capped at 3.9 GiB and was under memory pressure. Grafana's image (about 5 GB uncompressed) also took almost 5 minutes to pull, and Grafana's startup was slowed by a 300m CPU limit and by downloading bundled plugins.

### 12.3 Remediation

1. Minikube was restarted (`minikube stop`, then `minikube start --memory 6144 --cpus 4`). Minikube refused to resize the existing cluster:

   ```text
   You cannot change the memory size for an existing minikube cluster. Please first delete the cluster.
   ```

   The cluster restarted normally with the old limit. Deleting the cluster was not done because it would remove all workloads, Secrets and volumes.

2. The Docker container limit was raised directly, without recreating the cluster:

   ```bash
   docker update --memory 6g --memory-swap 6g --cpus 4 minikube
   ```

   Afterwards `docker inspect` showed `mem=6442450944` and `nanocpus=4000000000`, and `docker stats` showed `mem=2.441GiB / 6GiB`. Argo CD pods and Applications recovered within a few minutes.

3. Grafana was still restarting. Its logs ended during bundled-plugin installation and port 3000 never opened. The values in Section 10.1 were changed (CPU limit raised to `1`, `GF_PLUGINS_PREINSTALL_DISABLED=true`, a longer liveness delay) and pushed (commit `8f1bc47`). The Application was re-applied with `kubectl apply` (see Section 13). The new Grafana pod reached `3/3 Ready` with `0` restarts.

**Limitation:** `docker update` is a runtime change. If the Minikube container is recreated (for example `minikube delete`), the 3.9 GiB cap returns. To make 6 GiB permanent, recreate the cluster with `minikube start --memory 6144 --cpus 4`.

## 13. GitOps boundary: how the Application objects are applied

The `monitoring-stack` Application object in the cluster is a copy applied with `kubectl apply`. It is not read from Git. Therefore:

- Changes to the **Helm values** inside `argocd/04-monitoring-prometheus.yaml` do not reach the cluster when pushed. They took effect only after the file was re-applied (`kubectl apply -f argocd/04-monitoring-prometheus.yaml`). The first values push (commit `484549d`) had no effect until this was noticed: the live Application spec did not contain the new values.
- Changes to the content of `monitoring/` **are** picked up automatically, because `monitoring-config` tracks that folder in Git.

An app-of-apps root Application would remove this gap; it was prototyped during the project review but not adopted (Section 15).

## 14. Verification commands and results

### Applications

```bash
kubectl get applications -n argocd
```

Final result: `microservices-demo`, `microservices-dev`, `microservices-prod`, `microservices-stage`, `monitoring-config` and `monitoring-stack` all `Synced` and `Healthy`.

### Monitoring pods

```bash
kubectl get pods -n monitoring
```

Final result: Alertmanager `2/2`, Grafana `3/3` (0 restarts), Prometheus Operator `1/1`, kube-state-metrics `1/1`, node-exporter `1/1`, Prometheus `2/2`.

### Cluster-wide

```bash
kubectl get pods -A
```

Final result: all pods `Running` or `Completed`. Replica counts matched the values files (dev 1, stage 2, prod 3 per service).

### Prometheus (through a port-forward)

```bash
kubectl -n monitoring port-forward svc/monitoring-kube-prometheus-prometheus 9090:9090
# query: up{namespace="argocd"}     query: argocd_app_info
# API:   /api/v1/rules?type=alert
```

### Alertmanager

```bash
kubectl -n monitoring port-forward svc/monitoring-kube-prometheus-alertmanager 9093:9093
# GET  /api/v2/status      (loaded config)
# POST /api/v2/alerts      (test alert)
# GET  /metrics            (alertmanager_notifications_total / _failed_total)
```

### Grafana

```bash
kubectl -n monitoring port-forward svc/monitoring-grafana 3000:80
# GET /api/health, /api/datasources, /api/search?query=Argo
```

### ArgoCD UI

`argocd-server` is a `ClusterIP` Service with no ingress, so the UI is only reachable through a port-forward. After the Minikube restart the earlier forward had stopped and the UI showed as unreachable on localhost:

```bash
kubectl -n argocd port-forward svc/argocd-server 8080:443
# open https://localhost:8080  (self-signed certificate warning is expected)
```

## 15. Work investigated and not adopted

### 15.1 Repository restructure and a second repository

A full restructure of the repository was implemented in the working tree, then **discarded at the user's request**:

- moved the services to `services/`, the POC documents to `docs/` and the ArgoCD applications to `argocd/apps/`, with an app-of-apps `root-app.yaml`
- modernised the Dockerfiles (Node 22, `npm ci --omit=dev`, non-root user, `.dockerignore`)
- added `/health` and a dependency-free `/metrics` endpoint to both services, with tests
- rebuilt the Helm templates (probes, resources, security context, labels, per-service `ServiceMonitor`)
- rewrote the CI workflow (tests on pull requests, SHA-only tags, job-level permissions, build cache, a shared `scripts/set-image-tag.py`)
- removed the legacy `k8s/` manifests and the redundant ArgoCD Application

The same project was also committed as a single commit in a separate local repository (`Microservices-v2`, `origin` set to a not-yet-created GitHub repository). **Nothing from the restructure was pushed to GitHub, and no new GitHub repository was created.** The changes remain available locally as the git stash entry `v2-restructure` and in the `Microservices-v2` folder. Neither was deleted.

These changes were never executed against a cluster or CI: Node, Python and a usable Helm were not available on the workstation, so the services' tests and the Helm templates were not run.

### 15.2 Why application metrics were left out

Monitoring in POC-5 covers ArgoCD only. The microservices do not expose a `/metrics` endpoint, so no application-level metrics are collected. The restructure in Section 15.1 contained the application and Helm changes needed for that.

## 16. Git history and repository state

Commits pushed to `main` in POC-5:

| Commit | Purpose |
|---|---|
| `33c8305` | Add monitoring config: ServiceMonitors, alert rules, Applications 04 and 05 |
| `4fe9871` | Label alert rules with `release: monitoring` so Prometheus selects them |
| `484549d` | Enable Grafana; Alertmanager email through Secrets; `secrets-templates/` |
| `8f1bc47` | Tune Grafana: more CPU, disable plugin preinstall, patient probes |
| `27777eb` | Add the ArgoCD Grafana dashboard ConfigMap; enable ServerSideApply on `monitoring-config` |

Repository housekeeping performed:

- The commits were made on a temporary branch, `add-monitoring-config`, created from `origin/main` and pushed to `main` as fast-forwards. The branch was deleted after local `main` was brought up to date (`git checkout main && git pull`, a 15-commit fast-forward to `27777eb`).
- A `git stash push -u` of the restructure partly failed with `Permission denied` on empty directories (`helm/microservices/charts/`, `docs/`, `scripts/` and others). The stash was saved and verified to contain the 14 `services/` files before the working tree was reset. The empty leftover folders were harmless.
- Local `production` is behind its remote by 9 commits and was not touched.
- Final `git status` on `main`: up to date with `origin/main`, working tree clean.

## 17. Troubleshooting record

### 17.1 Alert rules not loaded in Prometheus

Cause: `ruleSelector` requires `release: monitoring`. Fix: add the label to the `PrometheusRule` (Section 8.2).

### 17.2 `monitoring-config`: app path does not exist

Cause: the `monitoring/` folder was not yet on GitHub `main`. Fix: commit and push, then hard-refresh the Application (Section 7.2 and 7.3).

### 17.3 Values change had no effect on the cluster

Cause: the `monitoring-stack` Application is applied with `kubectl`, not synced from Git. Fix: `kubectl apply -f argocd/04-monitoring-prometheus.yaml` (Section 13).

### 17.4 Grafana crash-looping and slow cluster

Cause: Minikube capped at 3.9 GiB, plus Grafana's slow startup. Fix: raise the container limit, tune Grafana (Section 12).

### 17.5 `minikube start --memory` refused

Minikube does not resize an existing cluster. `docker update` was used instead (Section 12.3).

### 17.6 `sleep` blocked and long waits

The command runner rejected foreground `sleep` chains. Waiting was done with bounded `until` loops and background commands.

### 17.7 ArgoCD UI unreachable on localhost

The port-forward had ended with the Minikube restart. It must be restarted after each cluster or terminal restart (Section 14).

## 18. Final status and remaining verification

### 18.1 Completed and verified during the project

- ArgoCD component metrics are scraped by Prometheus (four targets reporting `up == 1`), and `argocd_app_info` returns all Applications.
- Four ArgoCD alert rules are loaded in Prometheus.
- Alertmanager runs with the SMTP configuration from a Secret and reported email notifications sent with no failures.
- Grafana `13.4.0` is healthy, with two data sources and 29 dashboards including `ArgoCD`.
- `monitoring-config` and `monitoring-stack` are `Synced` and `Healthy`, and all cluster pods were `Running` or `Completed`.
- No credentials were committed; the repository was searched for the SMTP password and sender address before each push containing the template.

### 18.2 Items to verify separately

1. **Email receipt:** confirm in the mailbox (including spam) that the `TestAlert` message arrived. Only Alertmanager's send counters were verified.
2. **Rotate the app password:** the Gmail app password was shared in a chat session. Revoke and replace it, and update the `alertmanager-config` Secret.
3. **Grafana password:** the initial `admin` password is weak and was chosen for a local cluster. Change it before any wider exposure.
4. **Dashboard panels:** the ArgoCD dashboard was confirmed to exist through the Grafana API, but its panels were not reviewed in a browser. Panels for features not in use (ApplicationSets, notifications) may show no data.
5. **ApplicationSet controller:** record the root cause and the fix that resolved the crash loop, since it was not captured in this session.
6. **Persist the memory limit:** `docker update` is lost if the Minikube container is recreated. Recreate the cluster with `--memory 6144 --cpus 4` to make it permanent.
7. **Application objects outside GitOps:** `monitoring-stack` and `monitoring-config` were applied with `kubectl`. Decide whether to adopt an app-of-apps root Application so Git changes to the Application specs apply automatically.
8. **Ingress access to Grafana and ArgoCD:** the `grafana.local` ingress needs a hosts-file entry and `minikube tunnel`, which were not set up. ArgoCD has no ingress. Adding one is optional.
9. **Leftover resources in the `default` namespace:** duplicate `user-service`, `order-service`, `nginx` and a finished `dns-test` pod remain from the older `microservices-demo` Application and first manual deployments.
10. **Items from the project review (Section 5):** the Dockerfile, Helm chart, CI workflow and repository-layout recommendations were not implemented, and the microservices still expose no metrics.
11. **Alert tuning:** the thresholds (15 minutes, 10 minutes, 5 minutes) and the 4-hour repeat interval are initial values. Review them against real usage.

## 19. Conclusion

POC-5 added monitoring, alerting and dashboards to the GitOps platform. Prometheus now scrapes ArgoCD, alert rules detect unhealthy or out-of-sync applications and unavailable components, Alertmanager sends email through credentials held in Kubernetes Secrets, and Grafana presents Kubernetes, Prometheus, Alertmanager and ArgoCD dashboards. The monitoring definitions are stored in Git and deployed by ArgoCD, with the exception of the two Application objects and the Secrets, which are applied by hand.

The work also exposed and resolved several operational problems: alert rules not selected by Prometheus, Helm value changes that did not reach the cluster because the Application object is not GitOps-managed, and a Minikube memory cap that made Grafana and the control plane unstable. It also surfaced a crash-looping ApplicationSet controller that the new alert detected. The remaining work is operational: confirm email delivery, rotate the exposed app password and change the Grafana password, make the memory increase permanent, decide on an app-of-apps for the Application objects, and extend monitoring to the microservices themselves.
