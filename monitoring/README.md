# Monitoring content

Dashboards and alert rules shipped as ConfigMaps / PrometheusRules, applied by the
`monitoring-config` Argo CD application. The Prometheus stack itself is
`argocd/04-monitoring-prometheus.yaml`.

| File | Content |
|---|---|
| `argocd-alerts.yaml`, `argocd-dashboard.yaml`, `argocd-servicemonitors.yaml` | Argo CD alerts, dashboard and scrape config |
| `postgres-alerts.yaml`, `postgres-dashboard.yaml`, `postgres-servicemonitor.yaml` | PostgreSQL alerts, dashboard and scrape config |
| `processors-dashboard.yaml` | Stream processor throughput and consumer lag |
