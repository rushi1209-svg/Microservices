# POC-07 — Secrets Management and Supply-Chain Security (PLAN)

**Status:** Draft plan, nothing implemented yet
**Environment:** Windows 11, Docker Desktop, Minikube, Argo CD, Helm, GitHub Actions
**Builds on:** POC-02/04 (CI + GitOps), POC-05 (monitoring + PostgreSQL), POC-06 (Rollouts)

---

## 1. Goal

Make every secret reproducible from Git without exposing plaintext, and make sure only scanned, signed images built by our own pipeline can run in the cluster.

**Done when**
1. A fresh cluster plus `argocd` bootstrap comes up with **no `kubectl create secret` steps** (today `secrets-templates/README.md` lists about eight).
2. A PR that introduces a HIGH/CRITICAL-vulnerable image or a plaintext secret fails CI.
3. An unsigned or foreign image is rejected at admission; a pipeline-built one is admitted and canaries as before.

## 2. Current state (from the repo)

| Secret | Namespace | Created how today |
|---|---|---|
| `grafana-admin`, `alertmanager-config`, `grafana-postgres` | monitoring | by hand (`secrets-templates/README.md`) |
| `postgres-credentials` (5 keys) | database | by hand, then patched in a loop |
| `db-credentials` | dev / stage / prod | by hand, copy of a key in `postgres-credentials` |
| `microservices-repo` | argocd | local file `argocd/github-repo-secret.yaml` (gitignored) |
| Rollouts SMTP notification secret | argo-rollouts | by hand (POC-06 §9.4; login currently rejected) |
| `DOCKERHUB_USERNAME` / `DOCKERHUB_TOKEN` | GitHub Actions | repo secrets (fine, but long-lived token) |

Supply chain gaps: CI pushes `:latest` plus `:<sha>` with no scan, SBOM or signature; there are no NetworkPolicies; no admission policy.

## 3. Decisions

| Topic | Choice | Why / alternative |
|---|---|---|
| Secrets in Git | **Sealed Secrets** (Bitnami controller + `kubeseal`) | Works fully offline on Minikube, no external store, fits the Argo CD flow. *Alternative:* External Secrets Operator + Vault: more realistic for production, but adds a stateful Vault to run. Revisit as POC-07b. |
| Image scanning | **Trivy** in GitHub Actions | Free, one action, can also scan Helm/IaC and secrets in the repo. |
| SBOM | **Syft** (or Trivy `--format cyclonedx`) attached to the image | Cheap once the pipeline exists. |
| Signing | **cosign keyless** (GitHub OIDC) | No key to store, which fits the theme. |
| Admission | **Kyverno** | YAML policies, has `verifyImages` and the other checks we want; simpler than Gatekeeper/Rego. |
| Network | Kubernetes **NetworkPolicy** | Minikube's default CNI does not enforce it; start Minikube with `--cni=calico` (or cilium). |

## 4. Work breakdown

### Phase A — Secrets with Sealed Secrets
1. Add `argocd/12-sealed-secrets.yaml` (Helm chart `sealed-secrets`, namespace `kube-system`), sync-wave before the apps that consume secrets.
2. Install `kubeseal` locally; fetch the controller's public cert, and **back up the controller's private key** outside the repo (losing it makes every SealedSecret unrecoverable on cluster rebuild).
3. Generate the random values once, seal them, and commit under `secrets/<namespace>/*.sealedsecret.yaml`. Add an Argo CD Application (`argocd/13-sealed-secrets-config.yaml`) pointing at `secrets/`.
4. Convert, in this order (lowest blast radius first):
   `grafana-admin` → `grafana-postgres` → `db-credentials` ×3 → `postgres-credentials` → `alertmanager-config` → Rollouts SMTP secret → `microservices-repo`.
5. Remove the manual steps from `secrets-templates/README.md` (keep it as a rotation/runbook page) and delete `alertmanager.yaml.example`'s role as a manual input.
6. **Rotation test:** change one password end-to-end (DB roles are only initialised on an empty volume, so document the `ALTER ROLE` step, as the README already warns).

*Verification:* delete the `monitoring` and `dev` namespaces, let Argo CD recreate them, and confirm Grafana logs in and the dev services connect to PostgreSQL with no manual commands.

*Watch-outs:* SealedSecrets are bound to name + namespace by default; the same value in dev/stage/prod must be sealed three times. The `microservices-repo` secret is what lets Argo CD read Git, so keep a fallback until the controller path is proven (chicken-and-egg on a rebuild: apply this one first, by hand, if needed).

### Phase B — CI hardening (`.github/workflows/docker-build-push.yaml`)
1. Add least-privilege `permissions:` (`contents: write` only where the promotion step commits, `id-token: write`, `packages`/`security-events` only if used).
2. Build → **Trivy scan (fail on HIGH/CRITICAL, `ignore-unfixed: true`)** → push, in that order. Also run `trivy fs` (secrets + misconfig) over the repo, including the Helm chart.
3. Generate an SBOM per image and upload it as an artifact / attestation.
4. **Sign with cosign (keyless)** by digest, after push.
5. **Stop deploying by tag.** Have the promotion script write `image@sha256:<digest>` (or keep `<sha>` but verify the digest) into the values files, and drop pushing `:latest`.
6. Pin third-party actions by commit SHA; enable Dependabot for `github-actions`, the Dockerfiles and `package.json`.
7. Replace the long-lived Docker Hub token with a scoped, expiring one (note the date in the doc); make the push step run only on `main`.

### Phase C — Cluster policy
1. `argocd/14-kyverno.yaml` plus `argocd/15-policies.yaml` → `policies/`.
2. Start every policy in **Audit**, review the reports, then switch to **Enforce**:
   - `verifyImages`: images from `<dockerhub-user>/*` must carry a cosign signature from this repo's workflow identity.
   - Disallow `:latest`; require resource requests/limits (check what the chart already sets).
   - Require `runAsNonRoot`, `allowPrivilegeEscalation: false`, drop capabilities. Fix the chart's `securityContext` and Dockerfiles first if they fail.
   - Apply Pod Security Admission labels (`baseline` enforce, `restricted` warn) per namespace.
3. Exclusions: `kube-system`, `argocd`, `monitoring`, `argo-rollouts` and `kong` run third-party images, so scope `verifyImages` to the `dev`/`stage`/`prod` namespaces only.
4. Check that Kyverno does not block the Rollouts-generated ReplicaSets (policies target `Pod`; test an actual canary release).

### Phase D — Network isolation
1. Recreate Minikube with a policy-enforcing CNI (`minikube start --cni=calico`); note this rebuilds the cluster, so schedule it after Phases A–C are green **or** do it first while the cluster is cheap to rebuild, since Phase A makes rebuilds painless. **Recommendation: do the rebuild first.**
2. Per namespace: default-deny ingress and egress, then allow:
   - Kong → user/order services (prod); ingress-nginx → services (dev/stage if used)
   - services → PostgreSQL :5432 (`database` namespace)
   - order-service → user-service (if it calls it; confirm in code)
   - Prometheus → metrics ports; everyone → CoreDNS
3. Add the policies to the Helm chart (one template, enabled per environment) so they travel through the existing promotion flow.

## 5. Suggested order and effort

| # | Step | Effort | Risk |
|---|---|---|---|
| 1 | Minikube rebuild with Calico (optional, see D1) | 0.5 d | cluster downtime |
| 2 | Phase A: Sealed Secrets | 1–1.5 d | key loss, bootstrap ordering |
| 3 | Phase B: CI scan/SBOM/sign | 1 d | scan noise from base images |
| 4 | Phase C: Kyverno (Audit → Enforce) | 1 d | blocking legitimate pods |
| 5 | Phase D: NetworkPolicies | 1 d | silent breakage (DNS, scrape, DB) |
| 6 | Write-up + verification evidence | 0.5 d | |

## 6. Verification checklist (for the final document)

- [ ] `git grep` for known secret values returns nothing; `trivy fs --scanners secret` is clean
- [ ] Namespace-delete / cluster-rebuild test passes with zero manual secret steps
- [ ] A deliberately vulnerable base image fails the CI scan
- [ ] `kubectl run` with an unsigned image in `prod` is denied; the signed pipeline image is admitted
- [ ] A canary release of a signed image completes (Kyverno + Rollouts coexist)
- [ ] From a debug pod in `dev`, connections to `prod` services and to PostgreSQL are refused; the normal service paths still work
- [ ] Rotation of one DB password documented and tested

## 7. Open questions

1. Keep Docker Hub, or move to GHCR (simpler auth via `GITHUB_TOKEN`, native attestations)?
2. Is the cluster ever going to be more than local Minikube? If yes, plan POC-07b with External Secrets + Vault/cloud KMS.
3. Do the Dockerfiles run as non-root today? (Not yet checked; it decides how much work Phase C step 2 is.)
4. Fix the SMTP login (POC-06 §9.4) as part of moving that secret, or leave it for later?
