# Secrets runbook (AWS Secrets Manager + External Secrets Operator)

Secrets live **only in AWS Secrets Manager**. Git holds names, never values, not
even encrypted. External Secrets Operator (ESO) syncs each one into a Kubernetes
Secret. Non-secret configuration (feature flags, URLs, topic names) lives in the
Helm values files (`config:` in `helm/microservices/values*.yaml`) and is reviewed
like code.

```
AWS Secrets Manager ──(IAM / Pod Identity)── ESO ──▶ Kubernetes Secret ──▶ pod env
   microservices/<env>/db-credentials        ▲
   microservices/infra/*                     │ ExternalSecret = just a pointer, in Git
```

## Where things are

| Kubernetes Secret | Namespace | AWS secret (JSON) | ExternalSecret defined in |
|---|---|---|---|
| `db-credentials` | dev, stage | `microservices/<env>/db-credentials` `{password}` | the Helm chart (`templates/externalsecret.yaml`) |
| `db-credentials` | prod | `microservices/prod/db-credentials` `{password}` | the Helm chart (on the `production` branch) |
| `grafana-admin` | monitoring | `microservices/infra/grafana-admin` | `external-secrets/` |
| `grafana-postgres` | monitoring | `microservices/infra/grafana-postgres` | `external-secrets/` |
| `alertmanager-config` | monitoring | `microservices/infra/alertmanager-config` | `external-secrets/` |
| `postgres-credentials` | database | `microservices/infra/postgres-credentials` (6 keys) | `external-secrets/` |
| `argo-rollouts-notification-secret` | argo-rollouts | `microservices/infra/rollouts-notification` | `external-secrets/` |
| `superset-env` | superset | `microservices/infra/superset-env` (`SECRET_KEY`, `ADMIN_USER`, `ADMIN_PASSWORD`, `DB_PASS`) | `external-secrets/` |
| `order-simulator` | order-simulator | `microservices/infra/order-simulator` `{password}` (= `sim-dev-password` in `postgres-credentials`) | `order-simulator/` |
| `microservices-repo` | argocd | - | Not managed: local gitignored file, applied by hand (below) |

The `ClusterSecretStore` (`external-secrets/cluster-secret-store.yaml`) has no auth
block on purpose: ESO uses the AWS default credential chain.

## Local (Minikube) versus real AWS

Minikube has no AWS, so locally **Moto** (`aws-mock/`, in-memory) plays Secrets
Manager and ESO talks to it through the `extraEnv` block in
`argocd/14-external-secrets.yaml` with dummy credentials. On EKS, delete that
block (Pod Identity supplies the credentials), delete `argocd/15-aws-mock.yaml`
and `aws-mock/`; everything else stays. The AWS side (secrets with DR replication,
rotation hooks, ESO role, one IAM role per service via **EKS Pod Identity**) is in
`terraform/aws/` and has **never been applied**.

Moto forgets everything when its pod restarts. Re-seed it from the Kubernetes
Secrets (which persist): `scripts/aws-mock-seed.sh`.

## Rotating a secret

1. Put the new value in AWS (locally: `kubectl -n aws-mock exec deploy/moto -- python -c ...`,
   see `scripts/aws-mock-seed.sh`; on AWS: `aws secretsmanager put-secret-value --secret-id <name> --secret-string '{"password":"..."}'`).
   **No Git commit is needed.**
2. ESO picks it up within `refreshInterval` (5 m). To force it now:
   `kubectl -n <ns> annotate externalsecret <name> force-sync=$(date +%s) --overwrite`.
3. Apply the follow-up. Pods read Secrets as env vars at start-up, so they must be
   restarted, and a database password must also be changed inside PostgreSQL (the
   init scripts never alter an existing role):

| Secret | Follow-up |
|---|---|
| `db-credentials` (an env) **and** `postgres-credentials` key `app-<env>-password` | Same value in both. `kubectl -n database exec postgres-0 -- psql -U postgres -c "ALTER ROLE app_<env> PASSWORD '...'"`, then restart the env's pods (dev/stage: `kubectl -n <env> rollout restart deploy`; prod uses Rollouts: patch `spec.restartAt`) |
| `grafana-ro-password` (in `postgres-credentials`) **and** `grafana-postgres` | Same value. `ALTER ROLE grafana_ro ...`, restart `deploy/monitoring-grafana` |
| `superset-ro-password` (in `postgres-credentials`) | `ALTER ROLE superset_ro ...`, then update the password in Superset (Settings > Database Connections) |
| `sim-dev-password` (in `postgres-credentials`) **and** `order-simulator` | Same value. `ALTER ROLE sim_dev ...`; the CronJob picks it up on its next run |
| `exporter-password` | `ALTER ROLE exporter ...`, restart `deploy/postgres-exporter` |
| `postgres-password` | `ALTER ROLE postgres ...`, restart `sts/postgres` |
| `grafana-admin` | Grafana stores the admin password in its database after first start; also `grafana cli admin reset-admin-password` (untested here) |
| `alertmanager-config` | The operator reloads it by itself |
| rollouts notification | `kubectl -n argo-rollouts rollout restart deploy/argo-rollouts` |

With RDS, Secrets Manager's rotation Lambda changes the password in AWS and in
the database for you (`rotation_lambda_arn` in `terraform/aws`). For the in-cluster
PostgreSQL a custom Lambda would be needed.

**Verifying a database password:** connect through the service address, never
localhost. `pg_hba.conf` trusts `127.0.0.1`, so a localhost test passes with *any*
password.
```
kubectl -n database exec postgres-0 -- env PGPASSWORD='<pw>' \
  psql -h postgres.database.svc.cluster.local -U app_dev -d appdb_dev -tAc "select 'OK'"
kubectl -n dev exec deploy/user-service  -- wget -qO- http://127.0.0.1:3000/users
kubectl -n dev exec deploy/order-service -- wget -qO- http://127.0.0.1:3001/orders
```
(In prod, exec into a pod: `kubectl -n prod get pods`, there is no Deployment.)

## Adding a secret

1. Create it in AWS under `microservices/...` (and add the name to `secret_names` in
   `terraform/aws/main.tf`).
2. Add an `ExternalSecret` under `external-secrets/` (copy `grafana-admin.yaml`), or,
   for an app secret, use the chart's `database.remoteKey`.
3. Commit and push. Argo CD does the rest.

## Non-secret configuration

Add keys under `config:` in a values file (shared), or under `userService.config` /
`orderService.config`. They render as plain env vars. Never put a secret there.

## Adopting a hand-made Secret into ESO (no value change)

```
# (if it was a SealedSecret: kubectl -n <ns> delete sealedsecret <name> --cascade=orphan, which keeps the Secret)
scripts/aws-mock-seed.sh <ns> <name> microservices/<path>      # copy its value into AWS (local mock)
kubectl apply -f external-secrets/<name>.yaml                  # ESO adopts it in place
```
Verify the data hash is unchanged before and after.

## History: Sealed Secrets (retired)

Secrets were first committed as encrypted SealedSecrets (commit `5d10549` and
after), then moved to AWS Secrets Manager + ESO: cluster-level, dev and stage on
`main`, prod after the chart was promoted to the `production` branch (a patch of
only the chart changes, not a merge, because `production` has its own prod-only
commits). Each secret was adopted **in place** with no value change: delete the
SealedSecret with `--cascade=orphan` (keeps the Secret), apply the ExternalSecret,
confirm the data hash is identical. The Sealed Secrets controller, its Applications
and `secrets/` are gone from the repo. Old SealedSecret files are still in Git
history and can only be decrypted with the controller's old private key; keep that
key backup offline for as long as you might need to read the history, then destroy it.

## `microservices-repo` stays manual

The GitHub credential Argo CD uses to read this repo is a local, gitignored file
(`argocd/github-repo-secret.yaml`) applied by hand: any secret store would itself
be delivered from this Git repo, so it cannot bootstrap Argo CD, and if it breaks
Argo CD cannot repair itself. To rotate: create a new token, edit the file,
`kubectl apply -f` it, check the repo shows Successful in Argo CD, revoke the old
token. The repo is public, so the credential may not be needed for reads (untested).

## Rebuilding a cluster

1. Install Argo CD and apply `argocd/github-repo-secret.yaml`.
2. Apply the `argocd/*.yaml` Applications. Locally, also run `scripts/aws-mock-seed.sh`
   once Moto is up **if** the old Secrets still exist; on a truly empty cluster the
   values must be re-entered in AWS (Moto has no persistence). On AWS this step
   does not exist: Secrets Manager is the source of truth.
3. ESO recreates every Secret.
