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

## PostgreSQL secrets

Create these BEFORE syncing the `database` app and before applying the updated
`monitoring-stack` (Grafana's pod needs `grafana-postgres` to start).

```
kubectl create namespace database
GRAFANA_RO_PW=$(openssl rand -hex 16)
kubectl -n database create secret generic postgres-credentials \
  --from-literal=postgres-password=$(openssl rand -hex 16) \
  --from-literal=grafana-ro-password=$GRAFANA_RO_PW \
  --from-literal=exporter-password=$(openssl rand -hex 16)
kubectl -n monitoring create secret generic grafana-postgres \
  --from-literal=password=$GRAFANA_RO_PW
```

The init script (database/postgres.yaml) only runs when the data volume is
empty, so changing these passwords later also needs the DB roles updated.

## Per-environment application database logins

Each environment has its own database (`appdb_dev`, `appdb_stage`, `appdb_prod`)
and a read-only login (`app_dev`, ...). Create the passwords BEFORE syncing, because
the StatefulSet and the service pods reference these Secrets:

```
for e in dev stage prod; do
  PW=$(openssl rand -hex 16)
  kubectl -n database patch secret postgres-credentials --type merge \
    -p "{\"stringData\":{\"app-$e-password\":\"$PW\"}}"
  kubectl -n $e create secret generic db-credentials --from-literal=password=$PW
done
```

On a volume that already has data, create the databases and logins once after the
StatefulSet restarts (the script is idempotent):

```
kubectl -n database exec postgres-0 -- sh /docker-entrypoint-initdb.d/20-app-databases.sh
```

## Argo Rollouts notification secret

Needed for the "rollout aborted" email (argocd/07-argo-rollouts.yaml). Create it
BEFORE relying on abort notifications; the controller itself runs without it.

```
kubectl -n argo-rollouts create secret generic argo-rollouts-notification-secret \
  --from-literal=email-username='<smtp-username>' \
  --from-literal=email-password='<smtp-app-password>'
```

Then set `rollout.notifyEmail` (recipient) in `helm/microservices/values-03-prod.yaml`
on the `production` branch, and replace the placeholder `prometheus.local` host in
the notification template in argocd/07-argo-rollouts.yaml with a reachable
Prometheus URL. The controller reads the Secret at start-up: restart it after
creating the Secret (`kubectl -n argo-rollouts rollout restart deploy/argo-rollouts`).
