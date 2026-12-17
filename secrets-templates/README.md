# Secrets runbook (Sealed Secrets)

Secrets live in Git as **SealedSecrets** (encrypted with the cluster's public key)
under `secrets/<namespace>/<name>.sealedsecret.yaml`. The Argo CD app
`sealed-secrets-config` applies them and the controller (`kube-system`) decrypts
them into normal Secrets. Nothing is created with `kubectl create secret` any more.

| Secret | Namespace | Keys | Consumed by |
|---|---|---|---|
| `grafana-admin` | monitoring | `admin-user`, `admin-password` | Grafana |
| `grafana-postgres` | monitoring | `password` | Grafana SQL data source (= `grafana-ro-password`) |
| `alertmanager-config` | monitoring | `alertmanager.yaml` | Alertmanager |
| `postgres-credentials` | database | `postgres-password`, `grafana-ro-password`, `exporter-password`, `app-{dev,stage,prod}-password` | PostgreSQL, postgres-exporter |
| `db-credentials` | dev / stage / prod | `password` | user-service, order-service (= `app-<env>-password`) |
| `argo-rollouts-notification-secret` | argo-rollouts | `email-username`, `email-password` | Rollouts abort e-mail |
| `microservices-repo` | argocd | `type`, `url`, `username`, `password` | Argo CD's Git credential. **Deliberately not sealed**, see below. |

## Tools

Windows Application Control blocks downloaded `.exe` files, so `kubeseal` runs in
Docker. The Linux binary is cached in `.tools/` (gitignored).

```
# seal a brand-new secret (namespace, name, key=value ...; key=@file reads a file)
scripts/kubeseal.sh <ns> <name> key=value > secrets/<ns>/<name>.sealedsecret.yaml

# re-seal a live secret, optionally replacing keys (rotation)
scripts/seal-existing.sh <ns> <name> [key=value | key=@file ...]
```

Sealing is offline: it only needs `secrets/pub-cert.pem` (public, safe to commit).
SealedSecrets are bound to **name + namespace**: the same value in dev/stage/prod
must be sealed once per namespace.

## Rotating a secret: the general flow

1. `scripts/seal-existing.sh <ns> <name> <key>=$(openssl rand -hex 16)`
2. Commit and push `secrets/<ns>/<name>.sealedsecret.yaml` to `main`.
3. Argo CD syncs it; the controller updates the Secret (check
   `kubectl -n <ns> get sealedsecret <name>` shows `SYNCED True`).
4. Apply the **follow-up** below. Pods read Secrets as env vars at start-up, so
   they must be restarted, and a database password also has to be changed inside
   PostgreSQL (the init scripts only run on an empty volume and never alter an
   existing role).

### Follow-ups per secret

**`db-credentials` (an app environment, e.g. prod) + `app-<env>-password`**
Both secrets hold the same value, so rotate both with the *same* new value.
```
PW=$(openssl rand -hex 16)
scripts/seal-existing.sh database postgres-credentials app-prod-password=$PW
scripts/seal-existing.sh prod db-credentials password=$PW
# commit + push, wait for both to sync, then:
kubectl -n database exec postgres-0 -- psql -U postgres -c "ALTER ROLE app_prod PASSWORD '$PW'"
# dev / stage run Deployments:
kubectl -n dev rollout restart deploy
# prod runs Argo Rollouts (no Deployments); restartAt needs no plugin:
for r in user-service order-service; do
  kubectl -n prod patch rollout $r --type merge -p "{\"spec\":{\"restartAt\":\"$(date -u +%FT%TZ)\"}}"
done
```
Between the secret syncing and the restart, running pods keep working on their
open connections; only *new* connections need the new password.

Verify after `ALTER ROLE` (tested on dev): the new password must log in and a wrong
one must not. **Connect through the service address**, not `localhost`: PostgreSQL's
`pg_hba.conf` trusts `local` and `127.0.0.1` connections, so a test run inside
`postgres-0` against localhost passes with *any* password and proves nothing.
```
kubectl -n database exec postgres-0 -- env PGPASSWORD='<password>' \
  psql -h postgres.database.svc.cluster.local -U app_prod -d appdb_prod -tAc "select 'OK'"
```
Then check the services answer (`wget` is available in the pods; the ports differ):
```
kubectl -n <env> exec deploy/user-service  -- wget -qO- http://127.0.0.1:3000/users
kubectl -n <env> exec deploy/order-service -- wget -qO- http://127.0.0.1:3001/orders
```
In prod, the Rollouts have no Deployment: use `kubectl -n prod get pods` to find a
pod and `kubectl -n prod exec <pod> -- ...` instead of `deploy/...`.

**`grafana-ro-password` + `grafana-postgres`** (same value)
`ALTER ROLE grafana_ro PASSWORD '...'`, then
`kubectl -n monitoring rollout restart deploy/monitoring-grafana`.

**`exporter-password`**
`ALTER ROLE exporter PASSWORD '...'`, then
`kubectl -n database rollout restart deploy/postgres-exporter`.

**`postgres-password` (superuser)**
`ALTER ROLE postgres PASSWORD '...'`, then restart the StatefulSet
(`kubectl -n database rollout restart sts/postgres`) so its env matches.

**`grafana-admin`**
Grafana only reads the admin password on its first start; afterwards it is stored
in its database. Changing the Secret alone is not enough: also run
`kubectl -n monitoring exec deploy/monitoring-grafana -c grafana -- grafana cli admin reset-admin-password '<new>'`
(or change it in the UI), and keep the Secret in step.

**`alertmanager-config`**
Edit your local, gitignored `alertmanager.yaml` (start from
`alertmanager.yaml.example`), then
`scripts/seal-existing.sh monitoring alertmanager-config alertmanager.yaml=@alertmanager.yaml`,
commit, push, and delete the plaintext file. The operator reloads the config on its own.

**`argo-rollouts-notification-secret`**
After the Secret updates, restart the controller:
`kubectl -n argo-rollouts rollout restart deploy/argo-rollouts`. Note: the SMTP
login stored there is currently rejected (see POC-06 section 9.4). Set
`rollout.notifyEmail` in `values-03-prod.yaml` on the `production` branch and a
reachable Prometheus URL in `argocd/07-argo-rollouts.yaml`.

## Adopting a hand-made Secret

The controller will not overwrite a Secret it does not own. To bring an existing
one under management **without changing its value**:
```
scripts/seal-existing.sh <ns> <name>
kubectl -n <ns> annotate secret <name> sealedsecrets.bitnami.com/managed=true --overwrite
kubectl apply -f secrets/<ns>/<name>.sealedsecret.yaml   # or commit and let Argo CD apply it
```

## The controller key (do not lose it)

The controller's private key is the only way to decrypt what is in Git. If the
cluster is lost without a copy, every SealedSecret is unrecoverable and all
values must be recreated.

- Backup (kept **outside** the repo, never committed):
  `kubectl -n kube-system get secret -l sealedsecrets.bitnami.com/sealed-secrets-key -o yaml > master-key-backup.yaml`
  Store it offline (password manager / encrypted drive).
- The controller adds a new key about every 30 days (old ones are kept). Old
  SealedSecrets still decrypt, but anything sealed after a renewal needs the new
  key, so **refresh the backup** and re-fetch the cert afterwards:
  `kubectl -n kube-system get secret -l sealedsecrets.bitnami.com/sealed-secrets-key=active -o jsonpath='{.items[0].data.tls\.crt}' | base64 -d > secrets/pub-cert.pem`
- Restore on a rebuilt cluster: install the controller (Argo app `sealed-secrets`),
  `kubectl apply -f master-key-backup.yaml`, then
  `kubectl -n kube-system rollout restart deploy/sealed-secrets-controller`.

## The one secret that stays manual: `microservices-repo`

This is the GitHub username and token Argo CD uses to read this repo. It is kept
as a local, gitignored file (`argocd/github-repo-secret.yaml`) and applied by hand.
It is **not** sealed on purpose:

- **Bootstrap loop.** The SealedSecret for it would live in Git, and Argo CD needs
  this credential to read Git. On a new cluster it would have to be applied by
  hand anyway, so sealing saves no manual step.
- **Blast radius.** If it breaks, Argo CD cannot read the repo, including the
  `secrets/` folder, and cannot repair itself.
- **Extra work.** The Secret needs the label
  `argocd.argoproj.io/secret-type: repository`, which `seal-existing.sh` does not
  carry into the template.

Keep a copy of the token's value in a password manager. To rotate it: create the
new token in GitHub, edit the local file, `kubectl apply -f` it, then check
`argocd repo list` (or the Argo CD UI, Settings > Repositories) shows it as
Successful, and revoke the old token.

The repository is public, so Argo CD may be able to read it without any
credential; the token is then only needed for private access. This has not been
tested. Do not delete the Secret to find out without first checking that all
Applications stay `Synced`.

## Rebuilding a cluster

1. Install Argo CD, then create the repo credential by hand:
   `kubectl apply -f argocd/github-repo-secret.yaml` (local, gitignored file).
2. Apply `argocd/12-sealed-secrets.yaml`, restore the controller key (above).
3. Apply the remaining `argocd/*.yaml` Applications. `sealed-secrets-config`
   recreates every Secret; no `kubectl create secret` needed.

## Notes

- Dev, stage and prod each have their own database (`appdb_*`) and read-only
  login (`app_*`); Grafana is exposed at http://grafana.local through ingress-nginx
  (add `127.0.0.1 grafana.local` to the hosts file and run `minikube tunnel`, or
  `kubectl -n monitoring port-forward svc/monitoring-grafana 3000:80`).
- To add a new secret: seal it into `secrets/<ns>/`, commit, push. Argo CD does
  the rest.
