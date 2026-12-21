# POC-08 — Apache Superset: business dashboards on the application database

**Project:** Microservices
**Repository:** https://github.com/rushi1209-svg/Microservices.git
**Environment:** Windows 11, Docker Desktop (WSL2), Minikube (Docker driver), Kubernetes, Argo CD v3.6, Helm, External Secrets Operator, Apache Superset 5.0.0
**Document date:** 21 December 2026

---

## 1. Summary

POC-08 adds Apache Superset to the cluster so the application data in PostgreSQL can be explored and charted by people who are not looking at pods and metrics.

- **Deployment:** Superset runs from its Helm chart as an Argo CD Application (`argocd/17-superset.yaml`), in its own `superset` namespace, behind the nginx ingress at `superset.local`.
- **Secrets:** nothing sensitive is in Git. Superset's credentials come from AWS Secrets Manager (a Moto mock locally) through External Secrets Operator, the same way as every other secret in POC-07.
- **Data access:** Superset reads the application databases through a new **read-only** PostgreSQL role, `superset_ro`. It can `SELECT` and nothing else, and this was verified.
- **Content:** four database connections (`appdb`, dev, stage, prod) and one dashboard, **Orders overview** (7 charts on a virtual `orders_enriched` dataset), built through Superset's REST API and exported into the repository.
- **Capacity:** adding Superset overloaded the Minikube node, so the node, the WSL2 VM and the Superset worker were resized (section 9).

**State at the time of writing**

- All Argo CD Applications are `Synced` and `Healthy`, including `superset`.
- Dashboard "Orders overview" is published. All 7 charts return data through `http://superset.local`.
- The dashboard and connections are stored on a 2Gi PVC. A copy of the dashboard is in `superset/orders-overview/`.

**Not done**

- Nothing here has been applied to a real AWS account or EKS. The secrets are in the Moto mock.
- No TLS, no SSO, no Prometheus monitoring of Superset itself.

## 2. Requirement

- A BI tool for the application data, separate from the operational monitoring in POC-05.
- Deployed with GitOps like everything else, with no secrets in Git.
- Read-only access to the application databases.
- A working dashboard that stays available, and a copy of it in the repository.

### Grafana and Superset: why both

| | Grafana (POC-05) | Superset (this POC) |
|---|---|---|
| Question it answers | "Is the system healthy?" | "What is happening in the business data?" |
| Typical source | Prometheus (time-series metrics) | SQL databases (PostgreSQL) |
| Strength | Live metrics, alerting | Ad-hoc SQL, many chart types, self-service dashboards |
| Audience | Engineers, on-call | Analysts, product, business users |

Grafana already has a PostgreSQL data source (`grafana_ro`) and a small SQL dashboard, so the two overlap a little. Superset is the better fit when people need to explore data and build their own charts.

## 3. Architecture and data flow

```
 browser ── superset.local ──▶ nginx ingress ──▶ superset (web, gunicorn)
 (hosts entry + minikube tunnel)                  │            │
                                                  │            └─▶ superset-worker (Celery)
                                                  ▼
                              superset-postgresql (metadata, 2Gi PVC)   superset-redis (cache, queue)

 superset (web) ── superset_ro (SELECT only) ──▶ postgres.database : appdb, appdb_dev, appdb_stage, appdb_prod

 AWS Secrets Manager (Moto) ──ESO──▶ Secret superset-env ──▶ web, worker, init job
```

| Component | Role |
|---|---|
| `superset` Deployment | Web UI and API (image `apache/superset:5.0.0`) |
| `superset-worker` Deployment | Celery worker for async queries and cache warm-up |
| `superset-postgresql` StatefulSet | Superset's **own** metadata: users, dashboards, charts, connections. 2Gi PVC |
| `superset-redis-master` StatefulSet | Cache and Celery broker |
| `superset-init-db` Job | Chart hook: `db upgrade`, admin user, `superset init` |
| Application database (`database` namespace) | The data being analysed. Not owned by Superset |

Superset's metadata database is separate from the application database on purpose. Losing Superset's state never touches application data, and Superset never has write access to the application data.

## 4. Deploying Superset through Argo CD

### 4.1 Files

| File | Purpose |
|---|---|
| `argocd/17-superset.yaml` | The Application: Helm chart `superset` from `https://apache.github.io/superset`, release `superset`, namespace `superset` |
| `external-secrets/superset-env.yaml` | `ExternalSecret` that creates the `superset-env` Secret from `microservices/infra/superset-env` |
| `database/postgres.yaml` | Creates the `superset_ro` role (section 5) |
| `scripts/aws-mock-seed.sh`, `terraform/aws/main.tf`, `secrets-templates/README.md` | The new secret is registered with the seed script, Terraform's secret list and the runbook |

Like the other Applications, `17-superset.yaml` is applied by hand once (`kubectl apply -f argocd/17-superset.yaml`). `external-secrets/` is picked up by the existing `external-secrets-config` Application.

### 4.2 Key chart values

- `secretEnv.create: false` and `envFromSecret: superset-env`. The chart's default Secret ships a publicly known `SECRET_KEY`, so it is replaced by ours.
- `bootstrapScript` installs the PostgreSQL driver (`psycopg2-binary`) into Superset's virtualenv.
- Bundled PostgreSQL (metadata, 2Gi persistent) and Redis, with the `bitnamilegacy/*` images (see 4.4).
- Ingress: nginx, host `superset.local`.
- Resources: web 200m / 512Mi requests, 1 CPU / 1Gi limits; worker 100m / 512Mi requests, 1 CPU / **2Gi** limits.

### 4.3 The `superset-env` secret

`microservices/infra/superset-env` holds 14 keys. Four are real secrets, the rest are connection settings that the chart reads from the same Secret once `secretEnv.create` is false.

| Keys | Meaning |
|---|---|
| `SECRET_KEY`, `SUPERSET_SECRET_KEY` | Signs sessions and encrypts stored connection passwords. Same value in both |
| `ADMIN_USER`, `ADMIN_PASSWORD` | The admin login |
| `DB_PASS` | Password of Superset's own metadata database |
| `DB_HOST`, `DB_PORT`, `DB_USER`, `DB_NAME` | Metadata database address (`superset-postgresql`, 5432, `superset`, `superset`) |
| `REDIS_HOST`, `REDIS_PORT`, `REDIS_PROTO`, `REDIS_DB`, `REDIS_CELERY_DB` | Redis address and database numbers |

Values are random and generated locally. Create the secret by hand the first time, because the seed script only copies Kubernetes Secrets into Moto and ESO creates the Kubernetes Secret from Moto.

### 4.4 Problems met during the first deployment, and the fixes

| # | Symptom | Cause | Fix |
|---|---|---|---|
| 1 | `superset-postgresql-0` and `superset-redis-master-0` in `ImagePullBackOff` | Bitnami stopped serving `bitnami/postgresql` and `bitnami/redis` | `image.repository: bitnamilegacy/...` and `global.security.allowInsecureImages: true` |
| 2 | Postgres pod `CreateContainerConfigError`: key `postgres-password` not found | The Bitnami subchart also reads an admin password key from the Secret | `auth.secretKeys.adminPasswordKey: DB_PASS` |
| 3 | Init containers loop on `dial tcp :0` | `secretEnv.create: false` dropped the chart's Secret, which also held `DB_HOST`, `DB_PORT`, `REDIS_*` | Add those keys to `superset-env` |
| 4 | Web pod: "Refusing to start due to insecure SECRET_KEY" | Superset reads `SUPERSET_SECRET_KEY`, not `SECRET_KEY` | Add `SUPERSET_SECRET_KEY` to `superset-env` |
| 5 | `ModuleNotFoundError: No module named 'psycopg2'` | The bootstrap `pip install` went to the system Python, but Superset 5 runs from `/app/.venv` | Install into that venv (`uv pip install --python /app/.venv/bin/python`, falling back to `/app/.venv/bin/python -m pip`) |
| 6 | `UniqueViolation` on table creation; only 8 tables in the metadata DB | Two web pods started at once and raced to create the schema | Ran `superset db upgrade`, `superset fab create-admin`, `superset init` by hand in the web pod |
| 7 | Argo CD sync stuck on "waiting for healthy state" and re-applying old manifests | A running sync operation kept the old rendered values and could not be cancelled by patching the Application | Deleted and recreated the Application. It has no cascade finalizer, so the resources stay in place |
| 8 | Hand-patching StatefulSets did nothing | Argo CD's running operation reverted them, and a StatefulSet does not replace a pod that never became Ready | Fix the values in the Application, recreate it, then delete the stuck pods |

After these fixes the init Job also ran (as a hook on a later sync) and completed.

## 5. Read-only database access

Superset must be able to read the application data and must not be able to change it. A dedicated role does this.

- **Role:** `superset_ro`, created in the idempotent `20-app-databases.sh` init script in `database/postgres.yaml`.
- **Grants** on `appdb`, `appdb_dev`, `appdb_stage` and `appdb_prod`: `CONNECT`, `USAGE` on schema `public`, `SELECT` on all tables, and default privileges so new tables are readable too.
- **Password:** key `superset-ro-password` in the `postgres-credentials` Secret, passed to the pod as `SUPERSET_RO_PASSWORD` with `optional: true`. If the key is missing, Postgres still starts and the script skips the role.
- The init scripts only run on an empty data directory, so on an existing volume the role is created by running the script by hand:
  `kubectl -n database exec postgres-0 -- sh /docker-entrypoint-initdb.d/20-app-databases.sh`

**Verification** (connecting through the service address, never localhost, because `pg_hba.conf` trusts `127.0.0.1`):

| Database | `select count(*) from orders` |
|---|---|
| `appdb` | 168 |
| `appdb_dev` | 24 |
| `appdb_stage` | 48 |
| `appdb_prod` | 168 |

A `DELETE` as `superset_ro` is refused: `permission denied for table orders`.

## 6. Connections and the dashboard

Everything was created through Superset's REST API (login, CSRF token, then `/api/v1/...`), so it is scripted and repeatable.

### 6.1 Database connections

| ID | Name | Database |
|---|---|---|
| 1 | App DB (appdb, read-only) | `appdb` |
| 2 | App DB (dev, read-only) | `appdb_dev` |
| 3 | App DB (stage, read-only) | `appdb_stage` |
| 4 | App DB (prod, read-only) | `appdb_prod` |

All use `superset_ro` against `postgres.database.svc.cluster.local:5432`, are exposed in SQL Lab, and have DML turned off. A test query on each returned the counts above. A `DELETE` from SQL Lab is blocked twice: by Superset (`DML_NOT_ALLOWED_ERROR`) and by the database role.

### 6.2 Dataset

One virtual dataset, `orders_enriched`, on connection 1:

```sql
SELECT o.id, o.created_at, u.name AS customer, o.product, o.quantity, o.amount,
       o.quantity * o.amount AS revenue
FROM orders o JOIN users u ON u.id = o.user_id
```

### 6.3 Dashboard "Orders overview"

Published, slug `orders-overview`, URL `/superset/dashboard/orders-overview/`.

| Row | Chart | Type | Result |
|---|---|---|---|
| 1 | Total orders | Big number | 168 |
| 1 | Total revenue | Big number | 18,382.00 |
| 1 | Total units sold | Big number | 336 |
| 1 | Customers | Big number | 2 |
| 2 | Orders per hour | Line (hourly grain) | 168 points |
| 3 | Revenue by product | Bar | 4 products |
| 3 | Orders by customer | Donut | Alice 84, John 84 |

**One catch.** Charts created through the API have no saved `query_context`, and `GET /api/v1/chart/<id>/data/` then fails with "Chart has no query context saved". A `query_context` was built and saved for each chart (datasource, metrics, columns, order, form data). After that all 7 charts returned data.

## 7. Export of the dashboard into the repository

`GET /api/v1/dashboard/export/?q=[1]` produces a zip, unpacked into `superset/orders-overview/` (12 files: dashboard, 7 charts, dataset, the `appdb` connection, metadata). `superset/README.md` explains import and re-export.

- The connection file keeps the password masked as `XXXXXXXXXX`. Before committing, the export was searched for the real password and it was in no file.
- On import, Superset asks for the `superset_ro` password. It is `superset-ro-password` in `postgres-credentials`.
- Only the `appdb` connection is in the export, because the dashboard uses only that one. Connections 2 to 4 are not exported.

This copy matters because the dashboard lives in Superset's metadata database. If the PVC is lost (the volume's reclaim policy is `Delete`, and `minikube delete` removes it), the dashboard is restored from the export.

## 8. Access: hostname, tunnel and startup

- **Hosts file:** `127.0.0.1 superset.local` in `C:\Windows\System32\drivers\etc\hosts`. Editing it needs an elevated process; the first attempt silently did nothing because the UAC prompt was not approved, the second worked.
- **`minikube tunnel`:** with the Docker driver, the ingress is only reachable through a tunnel. It was first a child of the working session, so it died with it. It now runs detached (hidden process, log at `~/.minikube/tunnel.log`).
- **Fallback without the hosts entry:** `kubectl -n superset port-forward svc/superset 8088:8088`, then `http://localhost:8088`.
- **Startup after a reboot:** `scripts/start-local-cluster.ps1` waits for Docker, starts minikube if it is stopped, re-applies the container resource limits, re-seeds Moto and starts a detached tunnel. It is idempotent (tested on the running cluster) and logs to `~/.minikube/start-local.log`. A scheduled task, "Minikube local cluster", runs it 30 seconds after logon, with no admin rights. A real reboot has not been tested.

## 9. Capacity incident

Superset added four pods (web, worker, metadata Postgres, Redis) to a node that was already full.

**Symptoms.** `postgres-0` (the application database) went `0/1`; Redis and the Superset worker restarted repeatedly; Argo CD reported `ComparisonError` timeouts; the ESO webhook timed out. The worker was OOMKilled 7 times at its 1Gi limit.

**Diagnosis.** `kubectl describe node` showed limits at 96% of memory and 102% of CPU. The probes (`pg_isready` with a 1 s timeout) were failing on CPU contention, not crashing. The Docker VM had 7.6 GB of RAM and the Minikube container was capped at 4 CPUs and 6 GiB, so the node reported more memory than its container was allowed to use. The `superset-init-db` Job had also been running for 18 minutes on top of this.

**Fixes.**

| Change | Detail |
|---|---|
| WSL2 VM | `~/.wslconfig`: `memory=9GB`, `processors=8`, then `wsl --shutdown`. The Docker VM went from 7.6 GB to about 9 GB |
| Minikube | `minikube stop`, then `minikube start --memory=8192 --cpus=6` |
| Container limits | `minikube start` does **not** resize an existing container. Applied with `docker update --cpus 6 --memory 8g --memory-swap 8g minikube`. Lost on `minikube delete` |
| Moto | Restarting wiped the in-memory secrets. Re-seeded with `scripts/aws-mock-seed.sh`; all 9 ExternalSecrets returned to `SecretSynced` |
| Worker | Memory limit raised from 1Gi to 2Gi in `17-superset.yaml` |
| Init Job | The long-running `superset-init-db` Job (it repeated work already done by hand) was deleted |

The host has 15.8 GB of RAM and little of it free, so 8 GiB for Minikube is the practical ceiling on this machine.

## 10. Verification

| Check | Result |
|---|---|
| Argo CD `superset` | Synced, Healthy |
| Pods in `superset` | web, worker, `superset-postgresql-0`, `superset-redis-master-0` all Ready |
| `http://superset.local/health` | 200 |
| Login through the API (`admin`) | Access token returned |
| Dashboard `orders-overview` | Published |
| `GET /api/v1/chart/1..7/data/` | 200 for every chart |
| `superset_ro` write attempt | `permission denied` |
| ESO `superset-env` | `SecretSynced` |

## 11. Repository changes at a glance

| Area | Added or changed |
|---|---|
| Argo CD | `argocd/17-superset.yaml` |
| Secrets | `external-secrets/superset-env.yaml`; `superset-env` in `scripts/aws-mock-seed.sh`, `terraform/aws/main.tf` and `secrets-templates/README.md` |
| Database | `superset_ro` role and optional `SUPERSET_RO_PASSWORD` env in `database/postgres.yaml` |
| Content | `superset/orders-overview/` (12 files) and `superset/README.md` |
| Operations | `scripts/start-local-cluster.ps1` |

Main commits: `0c29fe9` (Superset, secret, role), `fc27357` (image, password-key and driver fixes), `03d6bbb` (dashboard export), `bb39553` (worker 2Gi), `7bd3c8f` (startup script).

## 12. Caveats

- **Moto is in memory.** After a Moto restart the secrets must be re-seeded from the Kubernetes Secrets (`scripts/aws-mock-seed.sh`). The new `superset-env` keys exist only there and in the Kubernetes Secret.
- **`DB_PASS` is also the metadata database's admin password** (`adminPasswordKey: DB_PASS`). Acceptable for a local POC, not for production.
- **Placeholder admin password in the values.** `init.adminUser.password` in `17-superset.yaml` is a placeholder (`admin`). It has no effect today because the admin user already exists and was created from `ADMIN_PASSWORD`, but it should be removed.
- **The init Job is not reliable here.** It raced with the web pods on first start and did not run by itself at first. The schema and admin user were finished by hand (section 4.4, row 6).
- **The dashboard is not in Git as code.** It is in Superset's PVC. The export in `superset/` is a snapshot and must be re-exported after changes.
- **The `docker update` limits and the `.wslconfig` setting are machine state**, not repository state.
- **Plain HTTP.** `superset.local` has no TLS.

## 13. Next steps

1. Remove the placeholder admin password from the values, and make the first-run initialisation deterministic (run the init Job once, or serialise the web pods' start).
2. Add TLS and, if the team grows, SSO instead of a local admin account.
3. Scrape Superset with Prometheus and add alerts for the web, worker and metadata database.
4. Use an external metadata database (or RDS) instead of the bundled Bitnami legacy image.
5. Define the dashboard as code (export on every change, or the import in a pipeline) so it is rebuilt from Git.
6. Add Row Level Security or per-environment roles if non-admin users are given access.
7. Apply the Terraform on a real account and move `superset-env` to real Secrets Manager.
8. Test the logon task across a real reboot.
