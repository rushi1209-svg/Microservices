# Kong config

| File | Content |
|---|---|
| `gateway.yaml` | `GatewayClass` and `Gateway` for the Kong proxy (unmanaged: uses the proxy installed by the chart) |
| `prometheus-plugin.yaml` | Prometheus metrics plugin used by the canary analysis and SLO check |

Deployed by `argocd/11-kong-config.yaml`; Kong itself by `argocd/10-kong.yaml`.
