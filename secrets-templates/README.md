# Monitoring secrets (created by hand, never committed)

Run these BEFORE syncing the monitoring-stack app, otherwise the Grafana and
Alertmanager pods cannot start (their Secrets are missing).

```
kubectl -n monitoring create secret generic grafana-admin \
  --from-literal=admin-user=admin \
  --from-literal=admin-password='<choose-a-strong-password>'

# copy alertmanager.yaml.example -> alertmanager.yaml, fill it in, then:
kubectl -n monitoring create secret generic alertmanager-config \
  --from-file=alertmanager.yaml=alertmanager.yaml
# then delete the filled-in alertmanager.yaml
```

Grafana is exposed through ingress-nginx at http://grafana.local. Add
`127.0.0.1 grafana.local` to `C:\Windows\System32\drivers\etc\hosts` and run
`minikube tunnel` (Docker driver), or use
`kubectl -n monitoring port-forward svc/monitoring-grafana 3000:80`.
