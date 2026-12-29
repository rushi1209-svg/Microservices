# POC-10 — Stream processors, pipeline hardening and KEDA lag-based autoscaling

**Project:** Microservices
**Repository:** https://github.com/rushi1209-svg/Microservices.git
**Environment:** Minikube, Argo CD, Helm, GitHub Actions, KEDA `2.21.2`, kube-prometheus-stack `95.0.0`, Kafka (SASL/PLAIN test broker)
**Document date:** 29 December 2026
**Audience:** engineers and reviewers who want to know what was built after POC-09, how it was tested, and what is still open

> Diagrams are Mermaid. They render on GitHub and in VS Code with a Mermaid preview extension.
> This POC continues POC-09, which ended with a plan. Everything below happened after POC-09 (commit `be06025`, 22 December 2026) up to commit `2b20beb`.

---

## 1. Summary

POC-09 explained why Prometheus, Grafana and Superset are all needed. This POC adds three things around them:

| Area | What was added | Status |
|---|---|---|
| **Stream processors** | One shared Helm chart (`helm/processor`) and four Argo CD apps for the Kafka consumers: normaliser, raw-archiver, ngsi-ld-mapper, history-writer. A Grafana dashboard for lag and errors. | Implemented (dev) |
| **CI/CD pipeline** | Pull request checks, one retry script for tag commits, SHA-only tag guard, a draft production release workflow, a Helm lint on pushes, Dependabot, pipeline documentation. | Implemented (prod release is a **draft**) |
| **KEDA** | KEDA installed by Argo CD, a `ScaledObject` template in the shared processor chart, and an end-to-end lag test. | Implemented and tested on Minikube; **not enabled for any processor yet** |

**Short version:** the platform now has consumers that can be deployed from one chart, a pipeline that checks changes before and after merge, and a chart that can scale a consumer on Kafka lag.

**Scope note.** Everything marked **Implemented** is committed and pushed to `main` unless it says otherwise. Section 9 lists what is **not** done, including one local-only change that is deliberately uncommitted.

---

## 2. What changed since POC-09

```mermaid
flowchart LR
    A["POC-09<br/>22 Dec<br/>plan: app metrics,<br/>alerts, dashboards"] --> B["Processors<br/>28 Dec<br/>shared chart,<br/>4 dev apps,<br/>lag dashboard"]
    B --> C["Pipeline<br/>28-29 Dec<br/>PR checks, retry script,<br/>prod draft, Dependabot"]
    C --> D["KEDA<br/>29 Dec<br/>install, template,<br/>e2e test, Helm lint"]
```

| Date | Commit(s) | Change |
|---|---|---|
| 24 Dec | `c903605`, `e165948` (merged 28 Dec) | Dockerfiles bumped from `node:22-alpine` to `node:26-alpine` (Dependabot) |
| 28 Dec | `a2a2161` | Shared processor chart, four dev values files, four Argo CD apps |
| 28 Dec | `62ac487` | Workflow that receives processor image tags and updates the DEV values |
| 28 Dec | `d42c8f4` | Grafana dashboard "Stream Processors - Lag and Errors" |
| 28 Dec | `86b8d77` | Placeholder processor image so the dev apps can run before real images exist |
| 28 Dec | `1a82987`, `2d11b3d` | DRAFT production release workflow, then pinned actions and an SLO check script |
| 28 Dec | `a230c5f` | Fix the DEV/STAGE tag push race: reset to latest `main` and re-apply, instead of rebasing |
| 29 Dec | `cce5eda`, `c1217b3`, `993c88b`, `0364576`, `60bb843`, `2bdc363`, `0f8e990` | Pipeline hardening (section 4) |
| 29 Dec | `e3fdd50`, merge `fe70e4e` | Dependabot PR #15: seven GitHub Actions updates |
| 29 Dec | `0a4c3a6`, `cee0455`, `45754c6` | KEDA install, `ScaledObject` template, end-to-end test |
| 29 Dec | `2b20beb` | Helm lint on pushes to `helm/` |

---

## 3. Stream processors on a shared chart

### 3.1 Why one chart

The four processors are Kafka consumers built in other repositories. They differ in topic, image and (for one) a database, not in shape. So they share `helm/processor`, and each processor is only a small values file plus an Argo CD Application.

```mermaid
flowchart LR
    RAW[("raw.events.v1")] --> N["normaliser"]
    N --> NORM[("normalised.events.v1")]
    RAW --> RA["raw-archiver"]
    RA --> S3[("object storage")]
    NORM --> M["ngsi-ld-mapper"]
    M --> ENT[("ngsi-ld.entities.v1")]
    ENT --> HW["history-writer"]
    HW --> DB[("PostgreSQL<br/>appdb_dev")]
    N -. failures .-> DLQ[("*.dlq.v1")]
    M -. failures .-> DLQ
```

Topic names come from the dev values files. raw-archiver reads `raw.events.v1` and writes each message unchanged to an object-storage bucket (`smartcity-dev-raw-archive`, a TODO that Terraform will supply), not to a topic. Dead-letter topics are `raw.events.dlq.v1`, `normalised.events.dlq.v1` and `ngsi-ld.entities.dlq.v1`.

### 3.2 What the chart renders

| Template | Purpose |
|---|---|
| `deployment.yaml` | One Deployment named after the release. Health on `/healthz`, metrics on `/metrics`, one port. |
| `service.yaml`, `serviceaccount.yaml` | Standard. |
| `servicemonitor.yaml` | Prometheus scrapes `/metrics` every 30s. Closes POC-09 gap G2 for the processors. |
| `externalsecret.yaml` | Kafka credentials from AWS Secrets Manager through External Secrets. Nothing secret in Git. |
| `scaledobject.yaml` | Optional KEDA autoscaling (section 5). |

**One naming rule does the wiring.** The Argo CD `releaseName` equals the processor name, which equals the Deployment name and the Kafka **consumer group**. KEDA and the lag dashboard rely on that.

**Contract for every processor image:** `GET /healthz`, `GET /metrics`, and the metric names `consumer_messages_processed_total{result}`, `consumer_dlq_messages_total`, `event_to_map_seconds`.

### 3.3 Deploying

Four Applications, `argocd/18` to `21`, each pointing at `helm/processor` with its own values file and the `dev` namespace. They use `SkipDryRunOnMissingResource=true` because the `ServiceMonitor` CRD comes from the monitoring stack (an earlier Application).

Processor repositories do not edit this repository by hand. They call `update-processor-tag.yaml` (a `repository_dispatch` event), which writes the new image tag into that processor's DEV values file.

### 3.4 Dashboard

`monitoring/processors-dashboard.yaml` is a ConfigMap picked up by the Grafana sidecar, with a `processor` variable. Panels: consumer lag now, error ratio, pods up, lag over time, throughput, errors, dead-letter rate, and event-to-map latency p95. Lag comes from `kafka_consumergroup_lag`. **No kafka-exporter is deployed in this repository** (only the metric name is referenced), so the lag panels stay empty until one runs against the dev Kafka.

---

## 4. Pipeline hardening

```mermaid
flowchart TD
    PR["Pull request"] --> PC["pr-checks.yaml<br/>tests, Trivy, helm, script syntax"]
    PC -->|merge| MAIN["main"]
    MAIN -->|"User-service / Order-service"| BUILD["docker-build-push.yaml<br/>scan, build, sign, DEV + STAGE tags"]
    MAIN -->|"helm/**"| HL["helm-lint.yaml"]
    PROC["processor repos"] -->|repository_dispatch| UPT["update-processor-tag.yaml"]
    TAG["git tag vX.Y.Z"] --> PROD["prod-release.yaml<br/>DRAFT, manual approval"]
    BUILD --> SCRIPT["push-tag-update.sh<br/>reset, edit, commit, push, retry"]
    UPT --> SCRIPT
    SCRIPT --> GIT[("Git: values files")]
    GIT --> ARGO["Argo CD syncs dev / stage"]
```

| Change | Why |
|---|---|
| **`pr-checks.yaml`**: API tests, Trivy secret and lockfile gate, Helm lint and render with every values file, script syntax check | Before this, a broken change was found only after it reached `main`. Read-only: never pushes or deploys. |
| **`push-tag-update.sh`**: one script for "reset to latest `main`, edit, commit, push, retry up to 5 times" | The loop was duplicated in two workflows. Resetting and re-applying, instead of rebasing, removes the push race. |
| **SHA-only tag guard** in `set-image-tag.py` and `set-processor-tag.sh` | Only a full 40-character commit SHA is accepted, so `latest` cannot reach a values file. |
| **`timeout-minutes` on every job** | A hung job no longer holds the shared concurrency group. |
| **`.gitattributes`** | Scripts and YAML are forced to LF, because they run on Linux and the repo is edited on Windows. |
| **Dependabot** with a prefix per ecosystem (`ci`, `docker`, `deps`) | Actions are pinned by SHA, so updates must be proposed. PR #15 bumped seven actions and was merged; dev and stage rolled onto the resulting image. |
| **`prod-release.yaml` (DRAFT)** | Verify the image signature, smoke-test STAGE, wait for manual approval, promote, verify, release. Has a setup checklist at the top. Not runnable until the placeholders are filled. |
| **`scripts/prod-slo-check.sh`** | Starting point for the post-deploy SLO check; metric names must be confirmed against the real Prometheus. |
| **`.github/README.md`** | Documents the flow, the workflows, the scripts and the rules the pipeline relies on. |

**Rules the pipeline keeps**

- Images are tagged with the commit SHA only. There is no `latest`.
- Only the pipeline edits image tags in the DEV and STAGE values.
- All tag-writing jobs share one concurrency group (`microservices-main-image-update`), so two never push to `main` together.
- Pushes made by the bot with `GITHUB_TOKEN` do not trigger other workflows. That is expected, not a bug.

**Path filters matter.** The build workflow runs only for `User-service/**`, `Order-service/**`, or its own file. A change to `argocd/`, `helm/` or `test/` starts no build. That gap is why `helm-lint.yaml` exists (section 5.6).

---

## 5. KEDA lag-based autoscaling

### 5.1 The problem

A Kafka consumer falls behind when producers send faster than it reads. The right signal for "add pods" is **consumer lag** (messages waiting), not CPU. A consumer that is slow on I/O can have low CPU and a growing backlog.

### 5.2 How it works

```mermaid
flowchart LR
    K[("Kafka<br/>topic + consumer group")] -- "lag" --> KEDA["KEDA operator"]
    KEDA -- "creates and feeds" --> HPA["HPA<br/>keda-hpa-name"]
    HPA -- "scales" --> D["Deployment<br/>the consumer"]
    D -- "commits offsets" --> K
    TA["TriggerAuthentication"] -. "username, password<br/>from the Kafka Secret" .-> KEDA
```

A `ScaledObject` with a Kafka trigger makes KEDA create a normal HPA. Desired replicas are roughly `lag / lagThreshold`, bounded by min and max.

### 5.3 Install: `argocd/22-keda.yaml`

- Argo CD Application using the official chart `keda` `2.21.2`, in namespace `keda`.
- Prometheus integration on for the operator and the metrics server, so KEDA is scraped by the monitoring stack.
- `ServerSideApply=true`, because KEDA's CRDs are too large for client-side apply (the last-applied annotation exceeds the 256 KiB limit).
- Result on Minikube: Application Synced and Healthy, three pods running.

### 5.4 The template: `helm/processor/templates/scaledobject.yaml`

Renders only when `autoscaling.enabled` is true. It produces:

- a **TriggerAuthentication** `<name>-kafka`, only when SASL is set. It reads `username` and `password` from the same Secret the consumer uses;
- a **ScaledObject** targeting the Deployment, with a `kafka` trigger.

| Setting | Meaning |
|---|---|
| `consumerGroup` | The release name (the same group the consumer joins) |
| `topic` | `autoscaling.kafka.topic`, or `config.INPUT_TOPIC` if empty |
| `lagThreshold` | Target lag per replica (default 50) |
| `maxReplicas` | Default 6; keep at or below the topic's partition count |
| `allowIdleConsumers: "false"` | KEDA never scales past the partition count |
| `sasl`, `tls` | In trigger metadata, **not** in the Secret (which holds only username and password) |
| `behavior` | Optional HPA behaviour, for example a slower scale-in |

**Defaults are safe:** `autoscaling.enabled: false`. No existing processor changed.

**One more change:** when autoscaling is on, the Deployment omits `replicas`. Otherwise Argo CD's `selfHeal` would keep resetting the count and fight KEDA.

**KEDA 2.21 note:** `pollingInterval` and `cooldownPeriod` apply only when `minReplicas` is 0 (or an idle count is set). With a minimum of 1, the HPA reads lag itself, about every 15 seconds. The chart's comments say so.

### 5.5 End-to-end test: `test/keda-lag/`

```mermaid
sequenceDiagram
    autonumber
    participant T as run.sh
    participant K as Test Kafka (SASL)
    participant C as Slow consumer (1 msg/s/pod)
    participant KE as KEDA + HPA
    T->>K: create topic, 6 partitions
    T->>C: deploy consumer (1 replica)
    T->>KE: ScaledObject rendered from the real chart
    T->>K: send 400 x 3 KB messages
    K-->>KE: lag rises
    KE->>C: scale out toward 6
    C->>K: drain lag to 0
    KE->>C: scale back in to 1
    T-->>T: PASS only if all four happened
```

It runs in a throwaway namespace `keda-test` and cleans up (`KEEP=1` keeps it). It exits 2 if KEDA is not installed.

**Result (clean namespace, `run.sh`):**

| Time | Lag | Replicas |
|---|---|---|
| t+0s | 242 | 1 |
| t+15s | 287 | 5 |
| t+30s | 191 | 6 |
| t+72s | 22 | 4 |
| t+86s | 0 | 2 |
| t+115s | 0 | 1 |

`PASS: scaled out to 6 replicas, lag drained to 0, scaled back in to 1`

This covers all four acceptance points: lag rises, pods scale out, lag drains, pods scale in.

### 5.6 Helm lint on pushes: `helm-lint.yaml`

- Runs on pushes to `main` that touch `helm/**`, `.github/scripts/helm-check.sh` or the workflow. Also manual.
- Both this workflow and `pr-checks.yaml` call one script, `.github/scripts/helm-check.sh`, so the rules cannot drift.
- The script lints and renders both charts with every values file. For each processor it also renders with `autoscaling.enabled=true` and **fails if no `ScaledObject` appears**. Without this, the template would never be rendered in CI, because autoscaling is off in every values file.
- Negative control: removing `scaledobject.yaml` makes the script exit 1; restoring it exits 0.
- First run on `2b20beb`: **success**.

---

## 6. Local verification on Minikube

The dashboards from POC-09 were checked on the local cluster.

| Dashboard | Result |
|---|---|
| Argo CD | Working |
| Grafana | Working |
| Superset | Working |
| Prometheus | Working |

Credentials for the local cluster are **not** recorded in this document. Retrieve them from the cluster Secrets.

**Local-only finding.** Minikube binds etcd, kube-scheduler and kube-controller-manager metrics to localhost, so Prometheus cannot scrape them and the default rules raise false alerts. A block that disables those monitors and rules was written in `argocd/04-monitoring-prometheus.yaml`. It is **intentionally uncommitted**. It must not reach a real cluster; it belongs in a future `argocd/local/` copy.

**Repository layout decision (advice, not yet implemented).** Keep one repository. Add a `local` environment for Minikube, and add the client's Git server as a second remote. Local is where pipeline and image changes are tried first, then the same commit goes to the client's dev. The split into `values-00-local.yaml`, `argocd/local/` and `argocd/client/` is still to do.

---

## 7. Success criteria

| # | Criterion | Result |
|---|---|---|
| 1 | KEDA installed by Argo CD | **Met.** `argocd/22-keda.yaml`, Synced and Healthy |
| 2 | `ScaledObject` template in the shared consumer chart | **Met.** `helm/processor/templates/scaledobject.yaml` |
| 3 | Lag rises, pods scale out, lag drains, pods scale in | **Met** on Minikube with SASL/PLAIN; run output in section 5.5 |
| 4 | Charts are checked before and after merge | **Met.** `pr-checks.yaml`, `helm-lint.yaml`; run `52495884472` succeeded |
| 5 | A bad processor values file or template fails CI, not Argo CD | **Met** for lint and render; the negative control confirms it |
| 6 | Enabling autoscaling does not fight Argo CD | **Met** by design (no `replicas` when enabled). Rendered Deployment checked; not yet observed on a live Application |
| 7 | Processors scale on lag in dev | **Not met.** No processor has `autoscaling.enabled: true` (section 8) |

---

## 8. Open items and caveats

| # | Item | Why it matters |
|---|---|---|
| O1 | **Dev processors are not autoscaled.** Their Kafka address is still the placeholder `kafka.kafka.svc.cluster.local:9092` (`TODO: confirm`). | Turning it on without a real broker would only break the scaler. |
| O2 | **SASL mechanism and TLS are unknown.** Only `plaintext` was tested. `scram_sha256`, `scram_sha512` and TLS are untested. | The template renders for `scram_sha512` (CI checks it), but it has not run against a real broker. |
| O3 | **KEDA must exist on the client's cluster** before any processor enables autoscaling. | The CRDs would be missing. |
| O4 | **`prod-release.yaml` is a draft** and has not been rehearsed with the updated actions. | Needs the `production` environment, a self-hosted `minikube` runner and confirmed names. |
| O5 | **Node version mismatch.** CI tests on Node 22; the Dockerfiles now use `node:26-alpine`. | Tests do not run on the runtime that ships. |
| O6 | **Which CI the client uses is unanswered.** | The GitHub Actions workflows would need porting if it is not GitHub. |
| O7 | **Local/client split not made.** `values-00-local.yaml`, `argocd/local/`, `argocd/client/` and a local-dev runbook do not exist. | The uncommitted monitor change has nowhere safe to live. |
| O8 | **POC-09 phases 1 to 5 are still proposed.** Order-service and User-service still expose no `/metrics`; there are no service alerts or service dashboard. | The processors have a ServiceMonitor and a dashboard; the two HTTP services do not. |
| O9 | Cleanups: delete the remote Dependabot branch for PR #15, and one stray Superset draft dashboard. | Housekeeping. |
| O11 | kafka-exporter is not deployed here, so `kafka_consumergroup_lag` (dashboard) has no source yet. KEDA reads lag from Kafka directly and is unaffected. | Lag panels stay empty until it is added. |
| O10 | `history-writer` uses the shared `app_dev` DB role. | Needs its own least-privilege role. |

---

## 9. Risks and trade-offs

| Risk | Mitigation |
|---|---|
| Autoscaling on a partition-limited topic | `allowIdleConsumers: "false"` and `maxReplicas` at or below the partition count |
| Scale-in kills consumers during a brief lag dip | Optional `behavior.scaleDown.stabilizationWindowSeconds`, used in the test |
| KEDA and Argo CD both control replicas | Deployment omits `replicas` when autoscaling is on |
| KEDA's large CRDs fail a normal sync | `ServerSideApply=true` |
| Tests passed on a plain-text-style broker only | CI renders the SASL path; a real-broker test is O2 |
| Path filters hide changes from the build workflow | Separate Helm lint workflow; extend filters if more paths need checks |
| Draft prod workflow mistaken for ready | Marked DRAFT in the file, the README and this document |
| Credentials | Kafka credentials come from External Secrets (POC-07); none in Git or in this document |

---

## 10. Conclusion

POC-09 gave the reasoning and a plan. This POC adds the delivery side of that platform:

```mermaid
flowchart LR
    A["Processor repos"] -->|"image tag"| B["update-processor-tag"]
    B --> C[("Git: dev values")]
    C --> D["Argo CD"]
    D --> E["Shared processor chart"]
    E --> F["Consumers in dev"]
    F -->|"metrics"| G["Prometheus + Grafana<br/>lag dashboard"]
    F -->|"lag"| H["KEDA"]
    H -->|"scales"| F
    I["PR checks + Helm lint"] -.guard.-> C
```

The processors deploy from one chart, the pipeline checks changes before and after merge, and lag-based scaling is installed, templated and proven end to end on Minikube. What remains is wiring it to real infrastructure: a confirmed dev Kafka address and SASL mechanism, KEDA on the client's cluster, and then `autoscaling.enabled: true` per processor.
