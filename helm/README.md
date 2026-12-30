# Helm charts

| Chart | Purpose | Values |
|---|---|---|
| `microservices` | `user-service` and `order-service` (Rollouts, services, ExternalSecret, analysis templates) | `values.yaml` plus `values-01-dev.yaml`, `values-02-stage.yaml`, `values-03-prod.yaml` |
| `processor` | One stream processor (Deployment, KEDA ScaledObject, ServiceMonitor) | `values.yaml` plus `values/<processor>-dev.yaml` |

Check a chart locally:

```
helm lint helm/microservices -f helm/microservices/values-01-dev.yaml
helm template helm/microservices -f helm/microservices/values-01-dev.yaml
```

Image tags in the values files are written by the CI pipeline, not by hand.
