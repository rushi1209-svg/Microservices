# POC-09 — Prometheus, Grafana and Superset: why we use all three, and how they fit together

**Project:** Microservices
**Repository:** https://github.com/rushi1209-svg/Microservices.git
**Environment:** Minikube, Argo CD, Helm, kube-prometheus-stack `95.0.0`, Apache Superset `5.0.0`, PostgreSQL
**Document date:** 22 December 2026
**Audience:** engineers and reviewers who ask "why three tools, and don't they do the same thing?"

> Diagrams are Mermaid. They render on GitHub and in VS Code with a Mermaid preview extension.

---

## 1. Summary

The platform is asked three different kinds of question. No single tool answers all three well, so we use three tools, each with one job:

| Question | Tool | Data it reads |
|---|---|---|
| "Is the system healthy right now? Is anything about to break?" | **Prometheus** (collect, store, alert) | Time-series metrics scraped from workloads |
| "Show me that health data so I can see it, correlate it and drill in." | **Grafana** (visualise) | Prometheus first, plus Alertmanager and read-only SQL |
| "What is happening in the business? Who ordered what, how much revenue?" | **Superset** (explore, self-service BI) | The application PostgreSQL databases |

**Short version:** Prometheus *knows*, Grafana *shows operations*, Superset *shows the business*. Prometheus is the only one that decides whether to page someone. Grafana and Superset never collect anything; they only read.

**What this POC delivers**

- The reasoning, with a capability comparison and decision rules (sections 2 to 6).
- A map of what is already implemented in this repository (section 8).
- A phased plan for what is still missing, mainly **application-level metrics**, which the services do not expose today (sections 9 and 10).

**Scope note.** This document was written from the repository contents (Helm values, Argo CD Applications, monitoring manifests, POC-05, POC-06 and POC-08). Nothing in section 9 has been applied or run yet. Items are marked **Implemented** or **Proposed**.

---

## 2. Three questions, three tools

```mermaid
flowchart LR
    subgraph Q["Questions people ask"]
        Q1["Is it healthy?<br/>Is it about to break?<br/>Is the canary safe?"]
        Q2["Can I see the trend,<br/>latency, errors, CPU?"]
        Q3["How many orders?<br/>Revenue by product?<br/>Who are the top customers?"]
    end

    subgraph T["Tool that owns the answer"]
        P["PROMETHEUS<br/>collect + store + alert"]
        G["GRAFANA<br/>operational dashboards"]
        S["SUPERSET<br/>business analytics"]
    end

    subgraph D["Data"]
        M[("Metrics<br/>time series")]
        DB[("PostgreSQL<br/>orders, users")]
    end

    Q1 --> P
    Q2 --> G
    Q3 --> S
    P --- M
    G -. reads .-> P
    S -. "SELECT only" .-> DB
```

The split follows the **shape of the data**:

- Metrics are small numbers sampled every 30 seconds, forever, and are cheap to keep as a time series. Prometheus stores them efficiently and can evaluate alert rules on them continuously.
- Business data is rows in tables that need joins, filters and group-bys. That is SQL, and Superset is built for SQL.

Forcing business questions into Prometheus, or alerting on SQL queries, works badly in both directions (see section 6).

---

## 3. What each tool is

### 3.1 Prometheus: the metrics engine and alert brain

Prometheus is a time-series database with a **pull** model. It scrapes `/metrics` endpoints on a schedule, stores the samples locally, and lets you query them with PromQL.

**Capabilities**

| Capability | What it means in practice |
|---|---|
| Pull-based scraping | Prometheus asks each target for metrics every `scrapeInterval` (30s here). A target that stops answering is itself a signal (`up == 0`). |
| Service discovery | The Prometheus Operator watches `ServiceMonitor` / `PodMonitor` objects, so scraping is declared in Git, not hand-configured. |
| Time-series storage | Local TSDB. Here: 3 days or 3 GB retention, 5 Gi PVC. Good for "now and recent past", not long-term history. |
| PromQL | Rates, ratios, percentiles (`histogram_quantile`), aggregation across pods. Example: 5xx ratio over 2 minutes. |
| Alert rules | `PrometheusRule` objects are evaluated continuously. When a condition holds for `for:` minutes, an alert fires. |
| Machine-readable HTTP API | Other systems query it: Grafana for charts, **Argo Rollouts for canary analysis**. |

**Limits.** No dashboards worth the name. Not for rows, joins or business entities. Short retention by design. High-cardinality labels (user ids, order ids) will hurt it.

### 3.2 Alertmanager: the delivery arm of Prometheus

Prometheus decides *that* something is wrong. Alertmanager decides *who hears about it*: grouping, de-duplication, silencing and routing (email via SMTP in this project). Its config contains an SMTP password, so it comes from a Secret and not from Git.

### 3.3 Grafana: the operational window

Grafana does not collect or store metrics. It is a **query-and-display layer** over many data sources.

| Capability | What it means in practice |
|---|---|
| Many data sources | Prometheus, Alertmanager and PostgreSQL (`grafana_ro`) are provisioned here. |
| Live time-series panels | Graphs, gauges and heatmaps that refresh every few seconds. Built for "what is happening now". |
| Dashboards as code | Sidecar loads any ConfigMap labelled `grafana_dashboard`, so dashboards are reviewed and versioned in Git. |
| Variables and drill-down | One dashboard, many services, via a `namespace` or `service` dropdown. |
| Alert visibility | Shows Alertmanager state next to the graphs that caused it. |
| Annotations | Mark deployments and rollouts on graphs ("latency rose after this release"). |

**Limits.** Not a BI tool. Weak at ad-hoc SQL exploration, self-service chart building for non-engineers, and rich business chart types. Its audience is engineers and on-call.

### 3.4 Superset: self-service analytics on business data

Superset is a BI platform. It connects to SQL databases and lets people explore data without writing application code.

| Capability | What it means in practice |
|---|---|
| SQL Lab | A browser SQL editor with history, saved queries and result export. |
| Virtual datasets | A saved SELECT becomes a reusable dataset. Ours is `orders_enriched` (orders joined to users, with revenue). |
| No-code chart builder | 40+ chart types (big number, bar, donut, line, pivot, map). Analysts build charts without a developer. |
| Dashboards with filters | Cross-filtering, date ranges, per-dashboard access. |
| Semantic layer | Define a metric once (`revenue = quantity * amount`) and reuse it everywhere. |
| Roles and row-level security | Control who sees which dataset. |
| Alerts and reports | Scheduled emailed reports and threshold alerts on SQL results (needs the Celery worker and SMTP; not yet enabled here). |
| Caching | Redis cache and async queries, so dashboards do not hit the database each time. |

**Limits.** Not real-time operational monitoring. Sub-minute freshness and metric alerting are not its strength. It needs its own metadata database and Redis, so it is the heaviest of the three (this already overloaded the Minikube node once; see POC-08 section 9).

---

## 4. How they differ

| | Prometheus | Grafana | Superset |
|---|---|---|---|
| **Primary job** | Collect, store, alert | Visualise operational data | Explore and visualise business data |
| **Stores data?** | Yes, metrics (TSDB) | Only its own config and dashboards | Only its own config and dashboards |
| **Data model** | Time series (name + labels + value) | Whatever the source returns | Tables and rows |
| **Query language** | PromQL | Source-specific (PromQL, SQL) | SQL, plus no-code builder |
| **Freshness** | 30s scrape | Seconds, live refresh | Minutes, cached |
| **Typical user** | SRE, the platform itself | Engineers, on-call | Analysts, product, business |
| **Alerting** | **Yes, the source of truth** | Can alert, but we do not rely on it | Scheduled reports and SQL threshold alerts |
| **Example question** | "p95 latency of order-service over 5m?" | "Show the last 6h of 5xx next to rollouts." | "Revenue by product this week?" |
| **Failure it detects** | Pod down, error spike, slow DB | The same, made visible | A business trend or anomaly |
| **Runs as** | Prometheus + Operator + Alertmanager | Grafana (part of kube-prometheus-stack) | Superset web, worker, Postgres, Redis |
| **Namespace here** | `monitoring` | `monitoring` | `superset` |
| **Host here** | in-cluster | `grafana.local` | `superset.local` |

### 4.1 The overlap, stated honestly

Grafana can query PostgreSQL, so it *can* draw an order count, and the project has a small SQL dashboard that does. That is fine for a few "database sanity" panels next to operational graphs. It stops being fine when someone wants to join tables, build a chart themselves, or share a business dashboard with non-engineers. That is Superset's job.

```mermaid
flowchart TD
    A{"What is the question about?"} -->|"System behaviour:<br/>rates, errors, latency,<br/>saturation, availability"| B{"Need to alert or<br/>gate a deployment?"}
    A -->|"Business entities:<br/>orders, customers, revenue"| C{"Who builds and<br/>reads it?"}

    B -->|Yes| P["PROMETHEUS rule<br/>(Alertmanager delivers)"]
    B -->|"No, just look at it"| G["GRAFANA dashboard<br/>on Prometheus"]

    C -->|"Analysts, product,<br/>self-service"| S["SUPERSET dataset + dashboard"]
    C -->|"Engineer, 2-3 DB health panels<br/>beside ops graphs"| G2["GRAFANA SQL panel<br/>(grafana_ro)"]
```

---

## 5. Why we need all three

### 5.1 What breaks if one is removed

```mermaid
flowchart LR
    subgraph full["With all three"]
        direction TB
        f1["Metrics collected and alerted"] --> f2["Ops can see and diagnose"] --> f3["Business can self-serve"]
    end

    subgraph noP["Without Prometheus"]
        direction TB
        n1["Nothing collects metrics"]
        n2["No alerts, no canary gate"]
        n3["Grafana has nothing to draw"]
        n1 --> n2 --> n3
    end

    subgraph noG["Without Grafana"]
        direction TB
        g1["Alerts still fire"]
        g2["But engineers query raw PromQL<br/>to diagnose, no shared dashboards"]
        g1 --> g2
    end

    subgraph noS["Without Superset"]
        direction TB
        s1["Business questions go to engineers"]
        s2["Each answer is a one-off SQL query<br/>or a new Grafana panel"]
        s1 --> s2
    end
```

| If we drop... | We lose | Consequence in this project |
|---|---|---|
| **Prometheus** | Collection, storage, alert evaluation | Argo Rollouts canary analysis (POC-06) has no metrics to query; the Kong plugin and `pg_up` have nowhere to go. Nothing pages anyone. |
| **Grafana** | Shared operational dashboards | Alerts fire but diagnosis means hand-written PromQL. No rollout-vs-latency view. |
| **Superset** | Self-service business analytics | Business questions queue behind engineers, or leak into Grafana as awkward SQL panels that analysts cannot edit safely. |

### 5.2 One incident, three tools

A release causes order creation to slow down and then fail. Each tool plays a different part.

```mermaid
sequenceDiagram
    autonumber
    participant K as Kong and services
    participant P as Prometheus
    participant AM as Alertmanager
    participant E as On-call engineer
    participant G as Grafana
    participant S as Superset
    participant B as Business owner

    K->>P: /metrics scraped every 30s
    P->>P: rule: 5xx ratio above 5% for 5m
    P->>AM: alert fires
    AM->>E: email: OrderServiceHighErrorRate
    E->>G: open Order Service dashboard
    G->>P: PromQL: error rate, p95, pod restarts
    P-->>G: series
    G-->>E: errors began at the 14:02 rollout
    E->>E: abort rollout / roll back
    B->>S: open Orders overview
    S->>S: SELECT from orders_enriched (read-only)
    S-->>B: orders per hour dipped 14:02 to 14:20
    Note over B,S: Impact in business terms:<br/>how many orders were lost
```

Prometheus detected and alerted. Grafana explained the cause. Superset quantified the business impact. Each answer used a different data shape.

### 5.3 Principle: one source of truth per kind of data

- **Alerts** come from Prometheus only. Grafana panels may *display* alert state; we do not maintain a second rule set in Grafana, which would drift.
- **Business metrics** come from the application database via Superset. We do not duplicate order counts as Prometheus counters just to chart them.
- **Dashboards** are code in Git for both Grafana (ConfigMaps) and Superset (exported YAML in `superset/`).

---

## 6. When *not* to use each tool

| Do not... | Because | Instead |
|---|---|---|
| Alert on a Superset or Grafana SQL query for service health | Slow, not designed for it, easy to silently stop | Prometheus rule on a real metric |
| Put `order_id` or `user_id` as a Prometheus label | Cardinality explosion, memory blow-up | Keep it in PostgreSQL, analyse in Superset |
| Use Prometheus as the long-term analytics store | 3-day retention, no joins | Superset on the database; add Thanos or Mimir only if long history becomes a requirement |
| Build the revenue dashboard in Grafana | Analysts cannot self-serve; no semantic layer | Superset |
| Give either UI write access to application data | Blast radius | Read-only roles (`grafana_ro`, `superset_ro`) |

---

## 7. Target architecture

```mermaid
flowchart TB
    subgraph users["People"]
        ENG["Engineers / on-call"]
        BIZ["Analysts / business"]
    end

    subgraph ing["Ingress (nginx)"]
        IG["grafana.local"]
        IS["superset.local"]
    end

    subgraph apps["Namespaces: dev, stage, prod"]
        US["user-service"]
        OS["order-service"]
        KG["Kong gateway<br/>prometheus plugin"]
    end

    subgraph dbns["Namespace: database"]
        PG[("PostgreSQL<br/>appdb_dev / stage / prod")]
        PE["postgres-exporter"]
    end

    subgraph mon["Namespace: monitoring"]
        PR["Prometheus"]
        AM["Alertmanager"]
        GR["Grafana"]
    end

    subgraph sup["Namespace: superset"]
        SW["Superset web"]
        SK["Celery worker"]
        SM[("Superset metadata DB")]
        SR[("Redis")]
    end

    subgraph gitops["GitOps"]
        GIT[("Git repo")]
        ARGO["Argo CD"]
        ARO["Argo Rollouts<br/>canary analysis"]
    end

    ESO["External Secrets Operator<br/>from AWS Secrets Manager"]
    MAIL["SMTP / email"]

    US -- "/metrics (proposed)" --> PR
    OS -- "/metrics (proposed)" --> PR
    KG -- "kong_http_requests_total" --> PR
    PE -- "pg_* metrics" --> PR
    PE --- PG
    ARGO -- "argocd_* metrics" --> PR

    PR -- "alerts" --> AM --> MAIL
    GR -- "PromQL" --> PR
    GR -- "alerts view" --> AM
    GR -. "grafana_ro SELECT" .-> PG
    ARO -- "PromQL gate" --> PR

    SW -- "superset_ro SELECT" --> PG
    SW --- SM
    SW --- SR
    SK --- SR

    ENG --> IG --> GR
    BIZ --> IS --> SW

    GIT --> ARGO
    ARGO -. "deploys all of the above" .-> mon
    ARGO -. deploys .-> sup
    ESO -. "Secrets" .-> GR
    ESO -. "Secrets" .-> AM
    ESO -. "Secrets" .-> SW
```

Key design points:

1. **Two read paths, never one write path.** Metrics flow *into* Prometheus. Both UIs only *read*. Neither touches application data with write permission.
2. **Superset has its own metadata database.** Losing Superset state never affects application data (POC-08).
3. **Prometheus is also a machine consumer.** Argo Rollouts queries it to promote or abort canaries (POC-06), so it is not just a back-end for Grafana.
4. **Everything is deployed by Argo CD from Git.** Secrets come from External Secrets Operator, never Git (POC-07).

---

## 8. What already exists in the repository (Implemented)

| Area | Evidence in repo | Status |
|---|---|---|
| Prometheus, Alertmanager, Grafana | `argocd/04-monitoring-prometheus.yaml` (`kube-prometheus-stack` 95.0.0; 30s scrape, 3d / 3 GB retention, 5 Gi PVC) | Implemented |
| Config as code | `argocd/05-monitoring-config.yaml` syncs `monitoring/` | Implemented |
| Argo CD metrics | `monitoring/argocd-servicemonitors.yaml` (4 targets) | Implemented |
| Argo CD alerts | `monitoring/argocd-alerts.yaml`: `ArgoCDAppOutOfSync`, `ArgoCDAppNotHealthy`, `ArgoCDSyncFailed`, `ArgoCDComponentDown` | Implemented |
| PostgreSQL metrics and alerts | `monitoring/postgres-servicemonitor.yaml`, `postgres-alerts.yaml`: `PostgresDown`, `PostgresExporterDown`, `PostgresTooManyConnections`, `PostgresDeadlocks` | Implemented |
| Grafana dashboards as code | `monitoring/argocd-dashboard.yaml`, `postgres-dashboard.yaml` | Implemented |
| Grafana SQL data source | `grafana_ro` on `appdb` (in Helm values) | Implemented |
| Gateway HTTP metrics | `kong-config/prometheus-plugin.yaml`: status code, latency, bandwidth | Implemented |
| Canary gate on Prometheus | `helm/microservices/templates/analysis-templates.yaml`: 5xx ratio, p95 latency, error ratio, DLQ, consumer lag | Implemented |
| Alert delivery | Alertmanager config from Secret `alertmanager-config`, via External Secrets | Implemented |
| Superset | `argocd/17-superset.yaml`, `superset/` export, `superset_ro` role, "Orders overview" dashboard (7 charts) | Implemented (POC-08) |
| Secrets | `external-secrets/` (grafana-admin, grafana-postgres, superset-env, alertmanager-config) | Implemented |

### 8.1 Gaps found while preparing this POC (Proposed work)

| # | Gap | Why it matters |
|---|---|---|
| G1 | `Order-service/app.js` and `User-service/app.js` expose only `/` and `/health`; there is **no `/metrics`** and no `prom-client` dependency. | Prometheus sees the services only through Kong (edge view). No per-pod request, latency, DB-pool or Node.js runtime metrics. |
| G2 | No `ServiceMonitor` for the two services. | Even with `/metrics`, nothing would scrape it. |
| G3 | No alert rules for the services themselves (error rate, latency, restarts, crash loops). Only Argo CD and Postgres are covered. | The most important failures are not paged. |
| G4 | No Grafana dashboard for the services (RED: Rate, Errors, Duration). | On-call has no first screen to open. |
| G5 | Grafana panels and Superset charts both exist for orders data, with no stated rule. | Duplicated effort, drift. This document's section 4.1 is that rule. |
| G6 | Superset has no Prometheus monitoring, TLS or SSO (POC-08 caveats). | The heaviest component is unobserved. |
| G7 | Prometheus retention is 3 days. | Fine for the POC; weekly trends need a longer-retention plan. |

---

## 9. Implementation plan (Proposed)

```mermaid
flowchart LR
    P1["Phase 1<br/>App metrics<br/>(G1, G2)"] --> P2["Phase 2<br/>Service alerts<br/>(G3)"] --> P3["Phase 3<br/>Service dashboard<br/>(G4)"] --> P4["Phase 4<br/>Superset hardening<br/>(G6)"] --> P5["Phase 5<br/>Cross-links and<br/>ownership (G5, G7)"]
```

### Phase 1: expose application metrics

Add `prom-client` to both services and publish `/metrics`. Keep labels low-cardinality: method, route template, status class. **Never** label with ids.

```js
// Order-service/app.js and User-service/app.js (sketch)
const client = require("prom-client");
client.collectDefaultMetrics();                       // CPU, memory, event loop, GC

const httpDuration = new client.Histogram({
  name: "http_request_duration_seconds",
  help: "HTTP request duration",
  labelNames: ["method", "route", "status"],
  buckets: [0.05, 0.1, 0.25, 0.5, 1, 2.5],
});

app.use((req, res, next) => {
  const end = httpDuration.startTimer();
  res.on("finish", () =>
    end({ method: req.method, route: req.route?.path || "unmatched", status: res.statusCode }));
  next();
});

app.get("/metrics", async (_req, res) => {
  res.set("Content-Type", client.register.contentType);
  res.send(await client.register.metrics());
});
```

Also export the `pg` pool gauges (total, idle, waiting) so database saturation is visible from the service side.

Then add a `ServiceMonitor` to the Helm chart, so it is deployed per environment through the same Argo CD flow:

```yaml
# helm/microservices/templates/servicemonitor.yaml (sketch)
apiVersion: monitoring.coreos.com/v1
kind: ServiceMonitor
metadata:
  name: {{ .Release.Name }}-services
spec:
  selector:
    matchLabels:
      metrics: "true"          # add this label to the user and order Services
  endpoints:
    - port: http
      path: /metrics
      interval: 30s
```

Prometheus is already configured with `serviceMonitorSelectorNilUsesHelmValues: false` and an empty namespace selector, so it will pick this up in every namespace without extra settings.

**Verify:** Prometheus `Targets` page shows the services `UP`; `http_request_duration_seconds_count` returns series in dev, stage and prod.

### Phase 2: alert on the services

Add `monitoring/services-alerts.yaml` (synced by the existing `monitoring-config` Application):

| Alert | Expression idea | For | Severity |
|---|---|---|---|
| `ServiceHighErrorRate` | 5xx ratio over 5m above 5% | 5m | critical |
| `ServiceHighLatencyP95` | `histogram_quantile(0.95, ...)` above 1s | 10m | warning |
| `ServicePodCrashLooping` | restarts increasing in 15m | 0m | critical |
| `ServiceDown` | `up{job=~".*-service"} == 0` | 2m | critical |
| `DBPoolExhausted` | waiting clients above 0 | 5m | warning |

Route in Alertmanager by `severity` label: critical to the on-call mailbox, warning to a lower-priority group. Production only should page; dev and stage use `warning` at most.

**Verify:** scale a service to zero in dev; `ServiceDown` fires and the email arrives (the same test pattern as POC-05).

### Phase 3: a service dashboard in Grafana

Add `monitoring/services-dashboard.yaml` as a ConfigMap labelled `grafana_dashboard: "1"`. Layout:

| Row | Panels |
|---|---|
| Golden signals | Request rate, error ratio, p50/p95/p99 latency (variable: `namespace`, `service`) |
| Saturation | CPU, memory, event-loop lag, DB pool waiting |
| Release context | Pod restarts, replica count, rollout annotations |
| Dependencies | Postgres `pg_up`, connections, deadlocks (existing exporter) |

**Verify:** dashboard appears after sync with no manual import; changing the `namespace` variable switches dev, stage and prod.

### Phase 4: harden Superset (observe the observer)

- Add a `ServiceMonitor` for Superset (or at least a pod-level availability alert via kube-state-metrics, which the stack already provides) and a Postgres/Redis check.
- Set pod resource requests and limits so Superset cannot starve the node again (POC-08 section 9).
- Enable Superset **Alerts and Reports** only if the business wants scheduled emails: needs the Celery beat, a headless browser or screenshot configuration, and SMTP. Treat it as optional.
- TLS and SSO are production items, outside this POC.

### Phase 5: cross-links and ownership

- Add a Grafana dashboard link to the Superset "Orders overview" description, and the reverse, so each tool points at the other for the question it does not answer.
- Add a Grafana annotation query for Argo CD sync and Rollouts events, so releases show on every graph.
- Decide retention: keep 3 days locally and only add long-term storage (Thanos or Mimir) if a requirement for trends beyond days appears.
- Use the table in section 4.1 as the written rule for where a new dashboard belongs.

### 9.1 Environments

| Environment | Prometheus alerts page? | Grafana | Superset |
|---|---|---|---|
| dev | No (warning only) | Same dashboard, `namespace=dev` | Connection to `appdb_dev` |
| stage | Warning, canary gate active | Same, `namespace=stage` | Connection to `appdb_stage` |
| prod | **Yes, critical to on-call** | Same, `namespace=prod` | Connection to `appdb_prod`, read-only |

One Prometheus, one Grafana and one Superset serve all three namespaces. In a real EKS setup, prod would normally get its own monitoring stack or remote-write target.

---

## 10. Success criteria

| # | Criterion | How to check |
|---|---|---|
| 1 | Every service pod is a Prometheus target and `UP` | Prometheus `/targets` |
| 2 | Killing a service pod raises an alert and an email within the rule's `for:` time | Controlled test in dev |
| 3 | One Grafana dashboard answers "is the order or user service healthy" in under 10 seconds | Walk-through with a teammate |
| 4 | A canary with injected 5xx is aborted by the Prometheus analysis | POC-06 test, now with per-pod metrics |
| 5 | An analyst builds a new Superset chart on `orders_enriched` with no code change | Demo |
| 6 | Neither Grafana nor Superset can write to application data | `DELETE` attempt fails (verified for Superset in POC-08; repeat for `grafana_ro`) |
| 7 | All dashboards, rules and monitors are in Git, nothing created by hand in a UI | `argocd app list` is Synced; UI edits are exported back |

---

## 11. Risks and trade-offs

| Risk | Mitigation |
|---|---|
| Three tools to learn and run on a small Minikube node | Superset is the heaviest; keep resource limits and consider running it on demand locally. |
| Alert noise | Few, symptom-based alerts (errors, latency, down), each with a `for:` window and severity routing. |
| Metric cardinality | Label review in code review: route template, method, status class only. |
| Two dashboards disagree | Clear ownership: Prometheus is truth for health, the database is truth for business numbers. |
| Prometheus is a single replica with 3-day retention | Acceptable for a POC; HA and remote storage are a production decision. |
| Credentials | Grafana, Alertmanager and Superset secrets stay in External Secrets (POC-07); read-only DB roles only. |

---

## 12. Conclusion

Prometheus, Grafana and Superset are not three versions of the same thing. They are a **pipeline with a split at the end**:

```mermaid
flowchart LR
    A["Workloads and database"] -->|"metrics"| B["PROMETHEUS<br/>detects"]
    B -->|"alerts"| C["ALERTMANAGER<br/>notifies"]
    B -->|"PromQL"| D["GRAFANA<br/>explains operations"]
    A -->|"SQL, read-only"| E["SUPERSET<br/>explains the business"]
    D --> F["Engineers act<br/>fix, roll back"]
    E --> G["Business decides<br/>plan, prioritise"]
    C --> F
```

The project already has the full platform in place except for one important piece: the services publish no metrics of their own. Phases 1 to 3 close that gap with a small code change, one `ServiceMonitor`, one rule file and one dashboard, all delivered through the existing GitOps flow.
