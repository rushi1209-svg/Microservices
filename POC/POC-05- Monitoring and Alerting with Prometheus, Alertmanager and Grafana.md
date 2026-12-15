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

- The `monitoring-stack` Application (`kube-prometheus-stack` chart `95.0.0`) and the new `monitoring-config` Application were `Synced` and `Healthy`, together with the four microservice Applications (one of them, `microservices-demo`, was retired afterwards; see Section 21).
- Prometheus scraped four ArgoCD targets (application-controller, server, repo-server, applicationset-controller) and returned `argocd_app_info` for every Application.
- Four ArgoCD alert rules were loaded in Prometheus: `ArgoCDAppOutOfSync`, `ArgoCDAppNotHealthy`, `ArgoCDSyncFailed` and `ArgoCDComponentDown`.
- Alertmanager loaded the SMTP configuration from a Secret. A test alert was accepted (HTTP 200), and Alertmanager reported email notifications sent with zero failures in every error category.
- Grafana `13.4.0` reported a healthy database, two data sources (Prometheus and Alertmanager) and 29 dashboards, including an `ArgoCD` dashboard.
- A final `kubectl get pods -A` showed every pod `Running` or `Completed`.
- A PostgreSQL database with a postgres-exporter was deployed through ArgoCD (the `database` Application). Prometheus reported `pg_up = 1`, four database alert rules were loaded, and Grafana ran SQL queries through a provisioned PostgreSQL data source, with a SQL dashboard (Section 19).
- The User and Order services were then connected to PostgreSQL with a separate database per environment (`appdb_dev`, `appdb_stage`, `appdb_prod`). After the CI build and the DEV and STAGE rollouts, `/users` and `/orders` returned live rows in dev (24 orders) and stage (48 orders). The same image was then promoted to production through a reviewed pull request into the `production` branch, and the prod pods were verified against `appdb_prod` (Sections 20.10 and 20.11).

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
9. Add a PostgreSQL database, monitor it in Prometheus with an exporter, and make it queryable with SQL from Grafana (Section 19).
10. Connect the User and Order services to the database, with an isolated database and read-only login for each environment (Section 20).
11. Clean up the leftover workloads in the `default` namespace and the obsolete manifests that created them (Section 21).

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
  06-database.yaml                   # Application: syncs the database/ folder
database/
  postgres.yaml                      # PostgreSQL StatefulSet, init script, exporter (Section 19)
monitoring/
  argocd-servicemonitors.yaml        # 4 ServiceMonitors for ArgoCD components
  argocd-alerts.yaml                 # PrometheusRule with 4 alerts
  argocd-dashboard.yaml              # ConfigMap holding the ArgoCD Grafana dashboard
  postgres-servicemonitor.yaml       # ServiceMonitor for postgres-exporter
  postgres-alerts.yaml               # PrometheusRule with 4 database alerts
  postgres-dashboard.yaml            # ConfigMap holding the SQL and health dashboard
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
| Repository clutter | `k8s/` raw manifests, `argocd/application.yaml` and `argocd/update-repo.json` duplicate or conflict with the Helm flow | Partly done later: `argocd/application.yaml` and `argocd/update-repo.json` were removed (Section 21); `k8s/` was not changed |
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

Final result: `microservices-demo`, `microservices-dev`, `microservices-prod`, `microservices-stage`, `monitoring-config` and `monitoring-stack` all `Synced` and `Healthy`. (At that time. `microservices-demo` was retired afterwards, and `database` was added; see Sections 19 and 21.)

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
| `59f6ca7` | Rename `POC-O2` (letter O) to `POC-02` so the POC files sort numerically (documentation commit `9954fc0` added this POC-05 file) |
| `6abc1ea` | Add PostgreSQL, postgres-exporter, the Grafana SQL data source, and database alerts and dashboard (Section 19) |
| `0a5d7c7` | Document the PostgreSQL work in this POC (Section 19) |
| `1caa628` | Connect the User and Order services to PostgreSQL with per-environment databases (Section 20) |
| `5800baf`, `320ba94` | Created by the CI workflow, not by hand: update the DEV image tags to `1caa628`, then promote the same image to STAGE |
| `6c5cc64` | Document the service connection in this POC (Section 20) |
| `eb00389` | On branch `promote-db-to-prod`: merge `main` into `production`'s history and set the prod image tags to `1caa628` (Section 20.10) |
| `7f93bdb` | Tip of `production` after the pull request was merged (Section 20.10) |
| `e0882b9` | Document the production promotion in this POC (Sections 20.10 and 20.11) |
| `e9de1b5` | Remove the retired `argocd/application.yaml` and the one-off `argocd/update-repo.json` (Section 21) |
| `9a2c3e2` | Add the PostgreSQL data-flow diagrams to this POC (Section 19.10) |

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
- PostgreSQL (`appdb`) runs with 168 sample orders; Prometheus reports `pg_up = 1`; Grafana's PostgreSQL data source reports `Database Connection OK` and a SQL query through Grafana's query API returned the expected rows; the read-only role was confirmed unable to write (Section 19).

- The User and Order services return data from PostgreSQL in dev and stage (24 and 48 orders respectively), CI built and promoted the new image, the per-environment databases and logins exist, and the isolation and read-only behaviour were confirmed in a throwaway PostgreSQL before deployment (Section 20).
- The same image was promoted to production through a pull request into the `production` branch. All six prod pods run image `1caa628`, `microservices-prod` is `Synced` and `Healthy`, and the prod endpoints returned data from `appdb_prod` (Sections 20.10 and 20.11).

### 18.2 Items to verify separately

1. **Email receipt:** confirm in the mailbox (including spam) that the `TestAlert` message arrived. Only Alertmanager's send counters were verified.
2. **Rotate the app password:** the Gmail app password was shared in a chat session. Revoke and replace it, and update the `alertmanager-config` Secret.
3. **Grafana password:** the initial `admin` password is weak and was chosen for a local cluster. Change it before any wider exposure.
4. **Dashboard panels:** the ArgoCD dashboard was confirmed to exist through the Grafana API, but its panels were not reviewed in a browser. Panels for features not in use (ApplicationSets, notifications) may show no data.
5. **ApplicationSet controller:** record the root cause and the fix that resolved the crash loop, since it was not captured in this session.
6. **Persist the memory limit:** `docker update` is lost if the Minikube container is recreated. Recreate the cluster with `--memory 6144 --cpus 4` to make it permanent.
7. **Application objects outside GitOps:** `monitoring-stack` and `monitoring-config` were applied with `kubectl`. Decide whether to adopt an app-of-apps root Application so Git changes to the Application specs apply automatically.
8. **Ingress access to Grafana and ArgoCD:** the `grafana.local` ingress needs a hosts-file entry and `minikube tunnel`, which were not set up. ArgoCD has no ingress. Adding one is optional.
9. **Leftover resources in the `default` namespace (resolved):** the duplicate `user-service` and `order-service`, `nginx` and the finished `dns-test` pod were removed, together with the `microservices-demo` Application that created the services. See Section 21.
10. **Items from the project review (Section 5):** the Dockerfile, Helm chart, CI workflow and repository-layout recommendations were not implemented, and the microservices still expose no metrics.
11. **Alert tuning:** the thresholds (15 minutes, 10 minutes, 5 minutes) and the 4-hour repeat interval are initial values. Review them against real usage.
12. **Database items (Sections 19 and 20):** the database dashboard panels were verified through Grafana's API, not viewed in a browser; the four database alerts were loaded but never fired; and a production-grade setup would need backups and a decision on the single-replica, 1Gi design.
13. **Production depends on a single database pod:** prod now reads `appdb_prod` from the same single-replica PostgreSQL (1Gi, no backups) as dev and stage. If that pod is down, `/users` and `/orders` return HTTP 500 and `/health` returns 503. Add backups and decide on high availability before relying on it beyond this demonstration. Also confirm the exact GitHub rule that required the pull request into `production` (see POC-04, Section 13.2); it was not shown in the command outputs.
14. **Grafana data source scope:** the Grafana PostgreSQL data source still points at the original demonstration database `appdb`, not at the per-environment databases. Add data sources for them if SQL dashboards on dev, stage or prod data are wanted.

## 19. PostgreSQL database and SQL querying from Grafana

### 19.1 Question and design decision

The question was whether SQL queries can be run from Prometheus and Grafana.

- **Prometheus cannot run SQL.** It is a time-series database queried with PromQL, and it only collects metrics from `/metrics` endpoints. A database is observed through an exporter, which turns database statistics (connections, transactions, deadlocks) into metrics. The exporter does not let a user run their own queries.
- **Grafana can run SQL**, through a PostgreSQL, MySQL or SQL Server data source, in Explore and in dashboard panels.

The project had no database: both services return hard-coded lists. The user chose to deploy **PostgreSQL inside the cluster** and to connect **both** an exporter for Prometheus and a SQL data source for Grafana.

### 19.2 Files added

| File | Purpose |
|---|---|
| `database/postgres.yaml` | ConfigMap with the init script, Service, StatefulSet (PostgreSQL 17, 1Gi volume), `postgres-exporter` Deployment and Service |
| `argocd/06-database.yaml` | ArgoCD Application that syncs the `database/` folder into namespace `database` |
| `monitoring/postgres-servicemonitor.yaml` | Prometheus scrapes the exporter on port `metrics` every 30s |
| `monitoring/postgres-alerts.yaml` | PrometheusRule with four database alerts |
| `monitoring/postgres-dashboard.yaml` | ConfigMap with the Grafana dashboard "PostgreSQL - SQL and Health" |
| `argocd/04-monitoring-prometheus.yaml` | Adds the Grafana PostgreSQL data source and its password variable |
| `secrets-templates/README.md` | Commands to create the new Secrets |

The image names were confirmed to exist before use (`postgres:17-alpine` and `quay.io/prometheuscommunity/postgres-exporter:v0.17.1`), and all five new manifests passed a Kubernetes server-side dry run before being committed.

### 19.3 Database design

The init script runs once, when the data directory is empty on first start. It creates:

| Object | Purpose |
|---|---|
| Database `appdb` | Created by the container through `POSTGRES_DB` |
| Role `grafana_ro` | Login role with `SELECT` only (granted on existing tables and by default privileges for new ones) |
| Role `exporter` | Login role with the built-in `pg_monitor` role, used only by postgres-exporter |
| Table `users` | `id`, `name`, `created_at`; two rows (John, Alice), matching the User Service sample data |
| Table `orders` | `id`, `user_id`, `product`, `quantity`, `amount`, `created_at`; 168 generated rows, one per hour for one week, so time-series panels have data |

The StatefulSet runs as user and group `70` (the `postgres` user in the Alpine image) with `fsGroup: 70`, sets `PGDATA` to a subdirectory of the volume, and uses `pg_isready` for readiness and liveness probes. Resource limits are 500m CPU and 384Mi memory.

### 19.4 Secrets

No database password is stored in Git. Two Secrets were created by hand before deployment, with randomly generated 32-character hex passwords (not displayed):

| Secret | Namespace | Keys |
|---|---|---|
| `postgres-credentials` | `database` | `postgres-password`, `grafana-ro-password`, `exporter-password` |
| `grafana-postgres` | `monitoring` | `password` (the same value as `grafana-ro-password`) |

The two values were compared and confirmed identical. The Grafana Secret must live in `monitoring` because Grafana's pod reads it. The Secrets were created **before** the push, because Grafana's pod references `grafana-postgres` and cannot start if it is missing. The creation commands are in `secrets-templates/README.md`.

### 19.5 Prometheus: exporter, ServiceMonitor and alerts

`postgres-exporter` connects as the `exporter` role to `postgres.database.svc.cluster.local:5432/appdb` and listens on port `9187` (port name `metrics`). The `ServiceMonitor` in `monitoring` selects the exporter Service (label `app.kubernetes.io/name: postgres-exporter`) in namespace `database`. The PrometheusRule carries the `release: monitoring` label that Prometheus requires (see Section 8.2).

| Alert | Expression (summary) | For | Severity |
|---|---|---|---|
| `PostgresDown` | `pg_up == 0` | 2m | critical |
| `PostgresExporterDown` | `up{job="postgres-exporter"} == 0` | 5m | warning |
| `PostgresTooManyConnections` | `sum(pg_stat_activity_count) > 0.8 * max(pg_settings_max_connections)` | 5m | warning |
| `PostgresDeadlocks` | `increase(pg_stat_database_deadlocks{datname="appdb"}[10m]) > 0` | none | warning |

These alerts use the same Alertmanager routing as Section 11, so they are emailed through the existing SMTP receiver.

### 19.6 Grafana PostgreSQL data source

The data source is provisioned from the Helm values (`grafana.additionalDataSources`), so it survives pod restarts and needs no manual setup:

```yaml
envValueFrom:
  PG_GRAFANA_PASSWORD:
    secretKeyRef: { name: grafana-postgres, key: password }
additionalDataSources:
  - name: PostgreSQL
    uid: postgres
    type: grafana-postgresql-datasource
    access: proxy
    url: postgres.database.svc.cluster.local:5432
    user: grafana_ro
    jsonData: { database: appdb, sslmode: disable, postgresVersion: 1700 }
    secureJsonData:
      password: $PG_GRAFANA_PASSWORD
```

The password reaches Grafana as an environment variable from the Secret, and Grafana substitutes `$PG_GRAFANA_PASSWORD` when it loads the provisioning file. The data source connects as the read-only role, so a mistaken or malicious query from a dashboard cannot modify data. `sslmode: disable` is acceptable for in-cluster traffic in this local environment; enable TLS for any wider use.

### 19.7 SQL dashboard

The ConfigMap `postgres-grafana-dashboard` (label `grafana_dashboard: "1"`, folder `Database`) is loaded by the Grafana sidecar, exactly as in Section 10.4. It contains five panels:

| Panel | Source | Query (summary) |
|---|---|---|
| PostgreSQL up | Prometheus | `pg_up` |
| Active connections | Prometheus | `sum(pg_stat_activity_count)` |
| Orders per hour | SQL | `date_trunc('hour', created_at)` count, filtered by `$__timeFilter(created_at)` |
| Revenue by product | SQL | `sum(amount * quantity)` grouped by `product` |
| Orders by customer | SQL | `orders` joined to `users`, count per name |

Example query for Grafana Explore (Code mode, PostgreSQL data source):

```sql
SELECT product, sum(amount * quantity) AS revenue
FROM orders
GROUP BY product
ORDER BY revenue DESC
```

In time-series panels the time column must be named `time` and the query should filter with `$__timeFilter(<column>)`.

### 19.8 Deployment and verification

The files were committed and pushed to `main` (commit `6abc1ea`), then applied:

```bash
kubectl apply -f argocd/06-database.yaml -f argocd/04-monitoring-prometheus.yaml
```

The Application objects are applied by hand (see Section 13), so applying `04` was required for the Grafana values to take effect. It restarted the Grafana pod, which dropped the earlier Grafana port-forward; it was started again.

| Check | Result |
|---|---|
| ArgoCD `database` Application | `Synced` and `Healthy` |
| Pods in `database` | `postgres-0` and `postgres-exporter` `1/1 Running`, 0 restarts; PVC `data-postgres-0` `Bound` (1Gi) |
| Row counts as `postgres` | `orders = 168`, `users = 2`; roles `grafana_ro` and `exporter` exist |
| Read-only role | `SELECT count(*) FROM orders` returned `168`; `DELETE FROM orders` returned `permission denied for table orders` |
| Prometheus | `pg_up = 1`; `sum(pg_stat_activity_count) = 3`; all four `Postgres*` alerts loaded |
| Grafana data source | Listed with `uid: postgres`; health check returned `Database Connection OK` |
| SQL through Grafana's query API | Units per product returned `[84, 84, 84, 84]` for Keyboard, Laptop, Monitor and Mouse |
| Dashboard | A search returned `PostgreSQL - SQL and Health` |

**Timing note:** immediately after the apply, `pg_up` returned no data and the Prometheus target showed health `unknown`. The ServiceMonitor was only about 70 seconds old; the first scrape and value arrived shortly afterwards. This was a first-scrape delay, not a fault.

### 19.9 Limitations

- At the time of this section the User and Order services did **not** use this database; they returned hard-coded lists. They were connected afterwards, to separate per-environment databases on the same server (Section 20). The `appdb` database described here remains the demonstration database used by Grafana.
- The database is a single replica with a 1Gi volume and no backups, which is suitable only for this local demonstration.
- The init script runs only on an empty volume. Changing the passwords in `postgres-credentials` later does not change the passwords of the existing roles; those would also need updating inside the database.
- The dashboard panels and the four database alerts were verified through APIs and rule listings. The panels were not viewed in a browser and none of the alerts has fired.

### 19.10 Data-flow diagrams

Three diagrams summarise the database setup. Figure 1 shows which login reads which database, Figure 2 shows the monitoring and alerting path, and Figure 3 shows how the database is deployed and where the passwords live. They describe the final state after Section 20, in which the services and the production environment are connected.

**Figure 1 — who reads which database**

```text
 dev services       stage services     prod services      Grafana (SQL)      postgres-exporter
 login app_dev      login app_stage    login app_prod     login grafana_ro   login exporter
      |                  |                  |                  |                  |
      | SELECT           | SELECT           | SELECT           | SELECT           | pg_stat_*
      v                  v                  v                  v                  v
+------------------------------------------------------------------------------------------------+
| Service "postgres"  :5432  (ClusterIP)   postgres.database.svc.cluster.local                   |
+------------------------------------------------------------------------------------------------+
      |                  |                  |                  |                  |
      v                  v                  v                  v                  v
+------------------------------------------------------------------------------------------------+
| Pod postgres-0   (StatefulSet, postgres:17-alpine, runs as uid 70, 1 replica, no failover)     |
|                                                                                                |
|  +-----------+   +-------------+   +------------+   +--------------------------------------+   |
|  | appdb_dev |   | appdb_stage |   | appdb_prod |   | appdb (original demo database)       |   |
|  | 24 orders |   | 48 orders   |   | 168 orders |   | 168 orders                           |   |
|  | app_dev   |   | app_stage   |   | app_prod   |   | read by grafana_ro and exporter      |   |
|  +-----------+   +-------------+   +------------+   +--------------------------------------+   |
|                                                                                                |
|  Volume 1Gi (PVC data-postgres-0)    ConfigMap postgres-init (scripts run once, empty volume)  |
+------------------------------------------------------------------------------------------------+
```

All five clients reach the same pod through one Service, but each application login can open only its own database. The services have no write access, and Grafana and the exporter use their own logins.

**Figure 2 — how the database is monitored and alerted**

```text
 +-----------------------+
 | PostgreSQL            |<-----------------------------------+
 | postgres-0, appdb     |                                    |
 +-----------------------+                                    |
        ^                                                     |
        | SQL as exporter (pg_monitor)                        | SQL as grafana_ro
        |                                                     | (direct query)
 +-----------------------+                          +------------------------+
 | postgres-exporter     |                          | Grafana                |
 | :9187/metrics         |                          | dashboards, SQL panels |
 +-----------------------+                          +------------------------+
        ^                                                     ^
        | scrape every 30s (ServiceMonitor)                   | PromQL
        |                                                     |
 +--------------------------------------------------------------+
 | Prometheus    evaluates the 4 database alert rules           |
 +--------------------------------------------------------------+
        |
        | firing alerts
        v
 +-----------------------+
 | Alertmanager          |--- SMTP ---> your inbox
 +-----------------------+
```

Prometheus never runs SQL. It reads metrics that the exporter builds from PostgreSQL's statistics. Grafana shows both views: metrics from Prometheus, and real rows queried directly from the database.

**Figure 3 — deployment and credentials**

```text
 GitHub (main)               ArgoCD                         Cluster, namespace "database"
 -------------------------   ------------------------       ---------------------------------------
 database/postgres.yaml  --> Application "database"   -->   ConfigMap  postgres-init
 argocd/06-database.yaml     auto-sync, prune,              Service    postgres :5432
 (contains no passwords)     self-heal                      StatefulSet postgres (+ 1Gi volume)
                                                            Deployment + Service postgres-exporter
                                                                      ^
 Secrets created by hand with kubectl (never in Git)                  |
   postgres-credentials  (ns database)     --- env vars --------------+   database pod, exporter
   db-credentials        (ns dev/stage/prod) --- env vars --> each environment's service pods
   grafana-postgres      (ns monitoring)   --- env vars --> Grafana (read-only SQL data source)
```

Git holds the manifests but no passwords. ArgoCD keeps the namespace in sync with Git, and the passwords reach the pods as environment variables from Secrets that were created separately.

## 20. Connecting the User and Order services to PostgreSQL

### 20.1 Objective and decisions

After the database was running, the User and Order services were connected to it. Two design decisions were made by the user:

| Decision | Choice | Reason |
|---|---|---|
| Database per environment | **Separate database per environment** (`appdb_dev`, `appdb_stage`, `appdb_prod`) on the same server, each with its own login | A bug or test in dev cannot change production data |
| Service behaviour | **Read-only** | `GET /users` and `GET /orders` read from PostgreSQL; there are no write endpoints |

The services keep the original project layout (`User-service/`, `Order-service/`); no restructuring was done.

### 20.2 Files changed

| File | Change |
|---|---|
| `User-service/db.js`, `Order-service/db.js` | New. Lazily created `pg` connection pool configured from `DB_HOST`, `DB_PORT`, `DB_NAME`, `DB_USER` and `DB_PASSWORD` (maximum 5 connections, 3 s connection timeout, 30 s idle timeout) |
| `User-service/app.js`, `Order-service/app.js` | Routes query the database; new `/health` endpoint; clean shutdown |
| `*/package.json`, `*/package-lock.json` | Dependency `pg` `^8.23.1` added |
| `*/tests/*.test.js` | Rewritten to mock the database module |
| `helm/microservices/templates/_helpers.tpl` | New `microservices.dbEnv` helper |
| `helm/microservices/templates/user-deployment.yaml`, `order-deployment.yaml` | Include the helper after `imagePullPolicy` |
| `helm/microservices/values.yaml` | New `database:` block, `enabled: false` by default |
| `helm/microservices/values-01-dev.yaml`, `-02-stage.yaml`, `-03-prod.yaml` | Enable the database and set `name` and `user` for the environment |
| `database/postgres.yaml` | New idempotent script `20-app-databases.sh` and three `APP_*_PASSWORD` environment variables on the StatefulSet |
| `secrets-templates/README.md` | Commands for the new per-environment Secrets |

### 20.3 Application changes

- `GET /users` (User Service) runs `SELECT id, name FROM users ORDER BY id`.
- `GET /orders` (Order Service) returns up to 100 rows with `id`, `userId`, `product`, `quantity`, `amount` (as a number) and `createdAt`.
- `GET /health` runs `SELECT 1` and returns `{"status":"ok","database":"up"}`, or HTTP `503` with `{"status":"degraded","database":"down"}` when the database is unreachable.
- A database error on a data route returns HTTP `500` with a generic message; the detail is logged, not returned to the client.
- On `SIGTERM` or `SIGINT` the HTTP server is closed and the pool is ended, so rolling updates do not drop connections abruptly.
- The Dockerfiles were not changed (they still use `node:18-alpine`); `pg` works with it.

**No Node.js was installed on the workstation**, so Docker was used for the Node steps:

- The lockfiles were updated with `npm install pg@^8 --package-lock-only` inside a `node:22-alpine` container. CI runs `npm ci`, which fails if `package.json` and the lockfile disagree, so a hand-edited `package.json` would have broken the pipeline.
- The tests were run in a container from a copy of each service folder, with `npm ci` followed by `npm test`, so no `node_modules` were written into the project. Result: **5 tests passed in each service (10 in total)**.
- The tests mock `../db`, so they verify the routes and error handling but do not connect to a real database. The first real end-to-end check happened after deployment (Section 20.7).

### 20.4 Helm chart changes

The helper adds the connection settings only when `database.enabled` is true:

```yaml
env:
  - name: DB_HOST     # postgres.database.svc.cluster.local
  - name: DB_PORT     # 5432
  - name: DB_NAME     # appdb_dev | appdb_stage | appdb_prod
  - name: DB_USER     # app_dev | app_stage | app_prod
  - name: DB_PASSWORD
    valueFrom:
      secretKeyRef: { name: db-credentials, key: password }
```

`name` and `user` use `required`, so rendering fails with a clear message if the database is enabled without them. Because `enabled` defaults to `false`, the older `microservices-demo` Application in the `default` namespace, which uses only the base values, receives no DB environment variables and no missing-Secret errors.

The CI workflow's tag-update script was reviewed against the new files. It only edits `tag:` lines under `userService` and `orderService`, and the new top-level `database:` key is ignored by it.

The local Helm executable was blocked by a Windows application control policy, so the chart was rendered and linted with the `alpine/helm` image in Docker. The base-values render contained no `DB_` variables, the dev render contained the block above, and `helm lint` passed for all three environment values files.

### 20.5 Per-environment databases

The script `20-app-databases.sh` (in the `postgres-init` ConfigMap, mounted in `/docker-entrypoint-initdb.d/`) loops over `dev`, `stage` and `prod` and, for each:

1. Creates the role `app_<env>` with the password from `APP_<ENV>_PASSWORD`, only if it does not exist.
2. Creates the database `appdb_<env>` only if it does not exist.
3. Creates the `users` and `orders` tables if missing, and seeds them only when empty. Seed sizes differ so the environments can be told apart: **24 orders in dev, 48 in stage, 168 in prod**.
4. Revokes default access (`REVOKE ALL ... FROM PUBLIC`), then grants `CONNECT` on that database only, plus `USAGE` on the schema and `SELECT` on the tables.

The script runs automatically on a first start with an empty volume. The existing volume already had data, so it was also run once by hand after the StatefulSet restarted.

**Test before deployment.** The script was extracted from the manifest and run twice in a throwaway `postgres:17-alpine` container:

| Check | Result |
|---|---|
| First and second run | Both succeeded; row counts stayed at 24, 48 and 168 (nothing duplicated) |
| `app_dev` reading `appdb_dev` | 24 orders returned |
| `app_dev` connecting to `appdb_prod` | `permission denied for database "appdb_prod"` |
| `app_dev` running `DELETE FROM orders` | `permission denied for table orders` |

### 20.6 Secrets

No application password is stored in Git. The Secrets were created before the push because the StatefulSet and the service pods reference them:

| Secret | Namespace | Content |
|---|---|---|
| `postgres-credentials` | `database` | Existing keys plus `app-dev-password`, `app-stage-password`, `app-prod-password` (random, 32 hex characters) |
| `db-credentials` | `dev`, `stage`, `prod` | Key `password`: the matching login password for that environment |

The password in each `db-credentials` was compared with the corresponding key in `postgres-credentials` and all three matched. Passwords were never printed. The commands are in `secrets-templates/README.md`.

### 20.7 Deployment sequence and verification

The changes were committed and pushed to `main` (commit `1caa628`).

1. **CI** ran the tests, built both images and pushed them tagged with the commit SHA. The workflow then committed `5800baf` (DEV tag update) and `320ba94` (STAGE promotion of the same image).
2. **ArgoCD `database` application** synced; the StatefulSet restarted once to receive the new password variables.
3. **The setup script was run by hand** against the live server:

   ```bash
   kubectl -n database exec postgres-0 -- sh /docker-entrypoint-initdb.d/20-app-databases.sh
   ```

   Result: `appdb_dev` 2 users and 24 orders, `appdb_stage` 2 users and 48 orders, `appdb_prod` 2 users and 168 orders; roles `app_dev`, `app_stage`, `app_prod` exist; the original `appdb` still held 168 orders.
4. **ArgoCD rolled out dev and stage.** Stage first received the chart change on the old image (about two minutes of rolling restarts with the deployments staying available), then the new image after CI updated the tag. Both Applications ended `Synced` and `Healthy`.

Verification through port-forwards to the running services:

| Check | Result |
|---|---|
| dev `user-service` `/health` | `{"status":"ok","database":"up"}` |
| dev `user-service` `/users` | John and Alice |
| dev `order-service` `/orders` | 24 orders, with `userId`, `product`, `quantity`, `amount` and `createdAt` |
| stage `user-service` `/health` | `{"status":"ok","database":"up"}` |
| stage `order-service` `/orders` | 48 orders |
| Prometheus | `pg_up = 1`; 2 connections shortly afterwards |
| Prod (at this stage) | Pods unchanged (running since before this change); the `production` branch contained no `database:` configuration. Prod was promoted afterwards (Section 20.10) |

The dev and stage counts (24 and 48) match the seed sizes, which confirms each environment reads its own database.

### 20.8 Issues encountered

- **Git Bash path rewriting:** commands such as `docker exec ... sh /scripts/...` and `kubectl exec ... sh /docker-entrypoint-initdb.d/...` failed because Git Bash rewrote the Unix path to `C:/Program Files/Git/...`. The cause was the shell, not the database or script. Setting `MSYS_NO_PATHCONV=1` fixed it.
- **Test harness environment:** the first throwaway-container runs failed with `role "root" does not exist`, because `docker exec` did not have `POSTGRES_USER` set the way the real pod does. Passing `POSTGRES_USER=postgres` fixed it.
- **A mistake in a verification query:** a `pg_stat_activity` check used an aggregate inside `GROUP BY` and returned a SQL error; the corrected query returned nothing because the services open connections only per request and close them after 30 seconds idle. The successful `/users` and `/orders` calls are the proof that the connection works.

### 20.9 Limitations

- All three environment databases share one PostgreSQL server (single replica, 1Gi volume, no backups). Separate databases isolate data and logins, but not capacity or availability.
- The services are read-only; there is no way to create or change orders through them.
- The services have no Kubernetes liveness or readiness probes; `/health` exists but is not wired into the Helm chart.
- No NetworkPolicy restricts which namespaces can reach PostgreSQL, and connections are not encrypted (`sslmode=disable` in the exporter and the Grafana data source; the services' connection pool does not enable TLS either).
- Prod now shares the same single PostgreSQL server as dev and stage (Section 18.2, item 13).
- The original `appdb` database is still used by Grafana and the exporter and is not used by the services.

### 20.10 Promotion to production

Dev and stage follow `main` and are updated by CI. Prod follows the separate `production` branch (`argocd/03-microservices-prod.yaml`, `targetRevision: production`), so it only changes when a reviewed pull request is merged into that branch. The promotion followed that process (see POC-04, Sections 7.4 and 8): the change was prepared on a branch and pushed, and the user reported the pull request into `production` as merged. The GitHub CLI was not installed on the workstation, so the pull request was handled by the user in GitHub, not by the assistant; its number, reviewers and any required checks were not shown in the command outputs and are not recorded here. **Nothing was pushed directly to `production`.**

**Starting point.** `production` was 23 commits behind `main` and 9 commits ahead of it (its own earlier pull-request merges). Prod was running image `34b80bf` without any database configuration.

**Preparation.**

1. A branch `promote-db-to-prod` was created from `origin/production`.
2. `origin/main` was merged into it without committing (`git merge --no-commit --no-ff origin/main`), which brought in the database-connected services, the chart changes, the `database/`, `monitoring/` and `secrets-templates/` folders, and the POC documents (35 files in the difference, mostly new files).
3. Conflicts occurred in three files only, the Helm values files, because CI and earlier prod promotions both edit the image tags:

| File | Resolution |
|---|---|
| `values-01-dev.yaml` | Took `main`'s version (the CI-managed DEV tag `1caa628` and the dev database block) |
| `values-02-stage.yaml` | Took `main`'s version (the CI-managed STAGE tag `1caa628` and the stage database block) |
| `values-03-prod.yaml` | Written by hand: both services set to the exact image verified in stage, `1caa62841452de9ddc66da1156381ef2261a10ee`, with 3 replicas each and `database: { enabled: true, name: appdb_prod, user: app_prod }` |

   `main` had carried a different, older order-service tag (`c5d6b92…`) in the prod file. It was deliberately **not** used; prod receives the same image for both services that was tested in stage.

4. The repository was checked for leftover conflict markers (none), and the prod Application file was confirmed unchanged from `production` (it still tracks `production`).
5. The chart was rendered and linted with the prod values using `alpine/helm` in Docker. The render showed both images at `1caa628`, `replicas: 3`, `DB_NAME=appdb_prod` and `DB_USER=app_prod`, and `helm lint` passed.
6. The merge was committed (`eb00389`) and pushed as the branch `promote-db-to-prod`, and the pull request link was given to the user.

**Prerequisites already in place.** The database `appdb_prod`, the login `app_prod` and the Secret `db-credentials` in namespace `prod` had been created earlier (Sections 20.5 and 20.6), so the new pods could start as soon as the merge was synced.

### 20.11 Production rollout and verification

After the pull request was merged, `production` was at `7f93bdb` and contained `eb00389`. A first fetch run immediately after the user reported the merge still showed the old `production` tip (`309e746`) and the prod pods unchanged; a second fetch a moment later showed `7f93bdb`. This was a timing delay, not a failed merge. ArgoCD was then given a hard refresh and rolled the Deployments forward with a rolling update, so the old pods kept serving until the new ones were ready.

| Check | Result |
|---|---|
| `values-03-prod.yaml` on `production` | Both tags `1caa62841452de9ddc66da1156381ef2261a10ee`; `name: appdb_prod`, `user: app_prod` |
| ArgoCD `microservices-prod` | `Synced` and `Healthy` |
| Pods in `prod` | 3 `user-service` and 3 `order-service`, all ready on image `1caa628`, 0 restarts (previously `34b80bf`) |
| Prod pod environment | `DB_HOST=postgres.database.svc.cluster.local`, `DB_NAME=appdb_prod`, `DB_USER=app_prod` |
| `user-service` `/health` | `{"status":"ok","database":"up"}`, HTTP 200 |
| `user-service` `/users` | John and Alice, HTTP 200 |
| `order-service` `/health` | `{"status":"ok","database":"up"}`, HTTP 200 |
| `order-service` `/orders` | 100 orders returned |
| PostgreSQL connections | `app_prod` held 2 connections to `appdb_prod` |
| All ArgoCD Applications | `database`, `microservices-demo`, `-dev`, `-stage`, `-prod`, `monitoring-config` and `monitoring-stack` all `Synced` and `Healthy` (`microservices-demo` was retired afterwards, Section 21) |

**About the 100.** `appdb_prod` holds 168 orders, but `GET /orders` returns at most 100 (`LIMIT 100` in the query), so 100 is the expected result, not a missing data problem.

The three environments now run the same image against their own database:

| Environment | Branch | Database | Seeded orders |
|---|---|---|---|
| dev | `main` | `appdb_dev` | 24 |
| stage | `main` | `appdb_stage` | 48 |
| prod | `production` | `appdb_prod` | 168 |

**Behaviour change in prod.** The previous prod pods did not use a database. After this promotion prod depends on PostgreSQL: if the database is unreachable, `/users` and `/orders` return HTTP 500 and `/health` returns HTTP 503.

**Rollback.** Revert the merge commit on the `production` branch through a pull request, or set the two prod tags in `values-03-prod.yaml` back to `34b80bf6cbe8d2ecc3e8259df704cafb447eabc1`. The database settings are off by default in the chart, so the older image would not need them. The prod database and Secret can stay in place.

**Housekeeping.** The branch `promote-db-to-prod` exists locally and on GitHub after the merge and can be deleted. It was not removed as part of this work.

## 21. Cleanup of the `default` namespace and obsolete manifests

### 21.1 Why

Once dev, stage and prod all ran the same database-connected image, the `default` namespace still held older workloads from the first manual deployments and from a base-values Application. They duplicated what the three environments already ran, so they were reviewed and removed.

### 21.2 What was in `default` before

| Item | Origin | Managed by ArgoCD? |
|---|---|---|
| Deployments `user-service` and `order-service` (2 replicas each) and their Services (`order-service` as `NodePort`, `user-service` as `ClusterIP`) | Application `microservices-demo`, which deployed `helm/microservices` with only the base `values.yaml` (stale image tag, database disabled) | Yes. The Application listed exactly these four resources and had no finalizer |
| Deployment `nginx` and its `NodePort` Service | An early manual test, 11 days old | No |
| Pod `dns-test` (status `Completed`) | An earlier DNS check | No |
| Service `kubernetes` and ConfigMap `kube-root-ca.crt` | Created by Kubernetes in every cluster | Not applicable; **never to be deleted** |

No Ingress and no other Application referenced any of these. The rest of the Applications deploy to `dev`, `stage`, `prod`, `database` and `monitoring`.

### 21.3 Sequence and a decision by the user

1. **First request:** the user asked to remove the `default` namespace leftovers. The assistant proposed to delete the `microservices-demo` Application together with its pods and services, plus `nginx` and `dns-test`. **The user declined that command twice**, giving the reason: *do not delete any microservice that is deployed on ArgoCD.* Nothing was deleted by that attempt.
2. **Step 1, non-ArgoCD items only:** after confirming from the Application's resource list that `nginx` and `dns-test` were not managed by it, the `nginx` Deployment, the `nginx` Service and the `dns-test` pod were deleted. The `user-service` and `order-service` Deployments, Services and pods stayed, and `microservices-demo` stayed `Synced` and `Healthy`.
3. **Step 2, retiring the Application:** the assistant explained that the remaining workloads belonged to `microservices-demo` and duplicated the environments, and offered to retire it if the user decided to. The user then explicitly agreed. The Application was deleted first, so that it could not recreate the pods. Because the Application had no finalizer, deleting it **did not** remove its resources, so the two Deployments and two Services were deleted explicitly. The pods went to `Terminating` and were gone shortly afterwards.

The two steps follow the user's rule: nothing deployed through ArgoCD was removed until the user had chosen to retire it.

### 21.4 Repository cleanup

The manifest of the retired Application and a one-off patch file were removed from `main` (commit `e9de1b5`):

| File removed | Reason |
|---|---|
| `argocd/application.yaml` | Defined `microservices-demo` (namespace `default`, base values). Left in the repo, anyone running `kubectl apply` on it would have recreated the Application |
| `argocd/update-repo.json` | A one-off patch used to change the Application's repository URL; no longer needed |

A search of the repository found no references to either file except the historical POC documents, which were left unchanged. The `production` branch still contains both files until `main` is next merged into it; they are not applied by anything. A leftover empty directory `argocd/apps/` on the workstation, created by the discarded restructure in Section 15.1, could not be removed by Git on Windows and is not tracked.

### 21.5 Verification

| Check | Result |
|---|---|
| Contents of `default` | Only the built-in Service `kubernetes` and ConfigMap `kube-root-ca.crt` |
| ArgoCD Applications | `database`, `microservices-dev`, `microservices-stage`, `microservices-prod`, `monitoring-config`, `monitoring-stack` — all `Synced` and `Healthy` |
| All pods (`kubectl get pods -A`) | 40 pods: 38 `Running` and 2 `Completed` (the one-off ingress admission jobs); none failing or pending |
| Environments unaffected | dev (2 pods), stage (4), prod (6), database (2) and monitoring (6) kept running, with no new restarts |

### 21.6 Notes

- The `microservices-demo` Application used only the base values, where `database.enabled` is `false`. This is why the database chart change of Section 20.4 did not affect it, and also why it never connected to a database.
- ArgoCD only deletes an Application's resources when the Application carries the `resources-finalizer.argocd.argoproj.io` finalizer. The retired Application had none, so cleaning up required deleting the resources separately.
- POC-01 to POC-04 still describe the earlier layout, including `microservices-demo` and the two removed files. That is accurate for the time they were written and was not edited.
- The unused `k8s/` folder of raw manifests (Section 5) was not touched.

## 22. Conclusion

POC-5 added monitoring, alerting and dashboards to the GitOps platform. Prometheus now scrapes ArgoCD, alert rules detect unhealthy or out-of-sync applications and unavailable components, Alertmanager sends email through credentials held in Kubernetes Secrets, and Grafana presents Kubernetes, Prometheus, Alertmanager and ArgoCD dashboards. The monitoring definitions are stored in Git and deployed by ArgoCD, with the exception of the two Application objects and the Secrets, which are applied by hand.

The work also exposed and resolved several operational problems: alert rules not selected by Prometheus, Helm value changes that did not reach the cluster because the Application object is not GitOps-managed, and a Minikube memory cap that made Grafana and the control plane unstable. It also surfaced a crash-looping ApplicationSet controller that the new alert detected. A PostgreSQL database with an exporter was added afterwards, so Prometheus tracks the database's health and Grafana can run SQL against it through a read-only data source (Section 19). Finally, the User and Order services were connected to the database, with an isolated database and read-only login per environment, and verified in dev and stage after CI built and promoted the new image (Section 20). The same image was then promoted to production through a reviewed pull request and verified there (Sections 20.10 and 20.11). The remaining work is operational: confirm email delivery, rotate the exposed app password and change the Grafana password, make the memory increase permanent, decide on an app-of-apps for the Application objects, and extend monitoring to the microservices themselves.
