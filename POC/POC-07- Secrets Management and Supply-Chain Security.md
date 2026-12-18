# POC-07 — Secrets Management and Supply-Chain Security

**Project:** Microservices
**Repository:** https://github.com/rushi1209-svg/Microservices.git
**Environment:** Windows 11, Docker Desktop, Minikube (Docker driver), Kubernetes, Argo CD, Helm, GitHub Actions
**Document date:** 17 December 2026

---

## 1. Summary

POC-07 removes secrets from Git and makes the build pipeline produce images that can be trusted.

- **Secrets (Phase A / 07b):** secrets live only in AWS Secrets Manager. External Secrets Operator (ESO) syncs them into Kubernetes Secrets. Locally, AWS is replaced by a Moto mock. A Terraform module for the real AWS side is written and validated but not applied.
- **Supply chain (Phase B):** CI scans the code and images with Trivy, builds the images, scans them, pushes only if clean, generates an SBOM, and signs the image and SBOM with keyless cosign. Dockerfiles are hardened and all actions are pinned.
- **Pod hardening (Phase C, partial):** the Helm chart now sets non-root, read-only root filesystem, dropped capabilities and resource limits on every workload.

**State at the time of writing**

- All 14 Argo CD Applications are `Synced` and `Healthy`. Dev, stage and prod pods are Running.
- Dev, stage and prod read `db-credentials` from an `ExternalSecret`. Sealed Secrets has been removed from the cluster and the repository.
- Dev, stage and prod all run the Phase B images (Node 22, non-root, cosign-signed) and the Phase C pod hardening. Prod was promoted through its own `production` branch with a canary (section 6.1).
- The image in prod is `5d860b52044a4043fae414447f03e77f0f48b892`, which also carries the Alpine busybox fix (section 5.5).

**Not done**

- The AWS side (Secrets Manager, replication, rotation Lambda, ESO role, Pod Identity, the S3 role) is validated with `terraform validate` only. It has never been applied to a real account.
- Kyverno admission policies and NetworkPolicies (Phases C and D of the plan). Section 8 explains why.
- Deploy-by-digest.

## 2. Requirement

- Secrets exist only in AWS Secrets Manager, with rotation and DR replication.
- The shared Helm chart creates an `ExternalSecret` that ESO syncs into a Kubernetes Secret.
- EKS Pod Identity gives each service its own IAM role. For example, only `citizen-services` can read the S3 evidence bucket.
- Non-secret configuration lives in values files.

I built this locally first, using Moto in place of AWS and dummy credentials, so the design runs on Minikube. Only the endpoint and credentials differ on EKS.

## 3. How a secret flows

```
AWS Secrets Manager (or Moto locally)
        │  ESO reads with the AWS default credential chain
        ▼
ClusterSecretStore aws-secrets-manager
        │
ExternalSecret (in the chart, or in external-secrets/)
        │  creates / owns
        ▼
Kubernetes Secret ──secretKeyRef──► Pod env var
```

- Rotation: change the value in AWS. ESO picks it up within the refresh interval (5 m). Pods read secrets at start, so they must be restarted to use the new value (prod uses a Rollout restart).
- The database password also has to be changed in PostgreSQL (`ALTER ROLE`). The runbook covers the order.

## 4. Phase A / 07b — Secrets

### 4.1 Sealed Secrets first, then replaced

I first built Sealed Secrets (encrypted secrets committed to Git). After the AWS requirement arrived, I replaced it with ESO. Existing secrets were adopted without recreating them: the SealedSecret was deleted with `--cascade=orphan`, so the Secret stayed, and ESO then took ownership. I compared a hash of each Secret's `.data` before and after; every one was identical.

### 4.2 Manifests

| File | Purpose |
|---|---|
| `argocd/14-external-secrets.yaml` | ESO Helm chart 2.15.0. `extraEnv` points it at Moto with dummy credentials; delete that block on EKS. |
| `argocd/15-aws-mock.yaml`, `aws-mock/moto.yaml` | Moto 5.2.7 as an in-memory Secrets Manager. It needs `enableServiceLinks: false`. |
| `argocd/16-external-secrets-config.yaml`, `external-secrets/` | The `ClusterSecretStore` and 5 ExternalSecrets for cluster-level secrets (Grafana admin, Grafana DB, Alertmanager config, Postgres credentials, Rollouts notification). |
| `helm/microservices/templates/externalsecret.yaml` | Per-environment `db-credentials` ExternalSecret, rendered when `secrets.external.enabled`. |
| `helm/microservices/templates/serviceaccounts.yaml` | One ServiceAccount per service, the hook for Pod Identity. |
| `helm/microservices/templates/_helpers.tpl` | `containerEnv` helper: non-secret `config` as plain env vars, and the database settings with the password via `secretKeyRef`. |
| `scripts/aws-mock-seed.sh` | Copies the live Kubernetes Secrets into Moto. Run it again whenever Moto restarts, because Moto keeps data in memory only. |
| `terraform/aws/` | Secrets with a DR replica, rotation hook, ESO role, one IAM role per service, and Pod Identity associations. A commented `citizen-services` S3 example is included. |
| `secrets-templates/README.md` | The runbook: rotation table, adopting secrets, rebuild order. |

### 4.3 Verification

- The ClusterSecretStore is `Valid` and all 8 ExternalSecrets are `SecretSynced`.
- Every adopted Secret kept an identical data hash; its owner became the ExternalSecret.
- Rotation test (dev): changed the value in the mock AWS only (no Git commit). The Secret updated, the database role was altered, and the new password logged in through the service address. Restarted pods served `/users` and `/orders`.
- Namespace-delete test: deleting `dev` was rebuilt by Argo CD with no manual steps.
- Prod cutover: the render diff was exactly 2 ServiceAccounts, 1 ExternalSecret and a `serviceAccountName` on each pod. The canary ran 10 / 50 / 100 % with all AnalysisRuns successful, and Kong returned 200 on `/users` and `/orders`.

### 4.4 Decisions and caveats

- `microservices-repo` (the Argo CD Git credential) stays a manual, gitignored file. Argo CD needs it before ESO can exist, so ESO cannot manage it.
- PostgreSQL trusts connections from localhost. A password test must go through `postgres.database.svc.cluster.local`.
- The Terraform has not been applied. Pod Identity, replication, rotation and the ESO role are unproven until it runs on EKS.
- The old Sealed Secrets private-key backup is in `C:\Users\emplo\sealed-secrets-backup\` and should be moved offline.

## 5. Phase B — Supply-chain security in CI

### 5.1 Pipeline

`.github/workflows/docker-build-push.yaml`:

```
test → repo-scan → build-and-push → promote-stage
                    │
                    ├─ build both images locally
                    ├─ Trivy gate on both images
                    ├─ push :<commit-sha> only (no :latest)
                    ├─ CycloneDX SBOM per image
                    ├─ cosign sign (keyless, by digest)
                    ├─ cosign attest SBOM (keyless)
                    └─ update DEV image tags
```

| Control | Detail |
|---|---|
| Repo scan | Fails on committed secrets or fixable HIGH/CRITICAL lockfile vulnerabilities. Manifest misconfigurations are reported but do not fail the build. |
| Image gate | Both images are scanned before anything is pushed. A failure in either blocks both. |
| Trivy | `.github/scripts/trivy.sh` runs Trivy v0.77.0 from a digest-pinned image. It has `fs`, `config` and `image` modes, and `gate` or `report` behaviour. |
| Signing | Keyless cosign through GitHub OIDC. No keys to store. The signature identity is the workflow file on `main`. |
| Permissions | Default read-only; only the build job gets `id-token: write` and `contents: write`. |
| Pinned actions | All third-party actions are pinned to full commit SHAs. |
| Dependabot | Weekly updates for Actions, both Dockerfiles and both npm projects. |

### 5.2 Dockerfile hardening

| Change | Reason |
|---|---|
| `node:18-alpine` → `node:22-alpine` | Node 18 is end of life. |
| `npm install` → `npm ci --omit=dev` | Exact lockfile versions, no test tools. |
| npm and npx removed from the runtime image | The service runs `node app.js`; npm's bundled packages were the last findings. |
| `USER node`, `NODE_ENV=production` | Runs as non-root (uid 1000). |
| `.dockerignore` added | Keeps `node_modules`, tests, `.git` and docs out of the build. |
| `apk upgrade --no-cache` after `FROM` | Picks up Alpine security fixes that were released after the base image was built (section 5.5). |

Result for each image, measured with Trivy: **64 HIGH/CRITICAL findings before, 0 after.**

### 5.3 Verification

- A full CI run passed: tests, repo scan, builds, image scans, pushes, SBOMs, signing, DEV update and STAGE promotion.
- Independent check with cosign from my own machine: both images verify against the identity `https://github.com/rushi1209-svg/Microservices/.github/workflows/docker-build-push.yaml@refs/heads/main` with issuer `https://token.actions.githubusercontent.com`. A wrong identity is rejected, and the SBOM attestation verifies.
- The gate was tested locally: the old image fails it, the hardened image passes it, and a planted fake token in the repo fails the repo scan.
- Dev and stage run Node 22 as uid 1000 and serve data.

### 5.4 Finding to follow up

A GitHub token sits in the local file `argocd/github-repo-secret.yaml`. I checked that it is gitignored, was never tracked, and is not in history or in a clean CI checkout. It should still be replaced with a scoped, expiring token.

### 5.5 A base-image CVE blocked the pipeline

A later run failed at the Trivy image gate on the User Service (the Order Service was skipped, so nothing was pushed or deployed). Trivy reported 3 HIGH findings, all in the Alpine layer of `node:22-alpine`: `busybox`, `busybox-binsh` and `ssl_client` at `1.38.0-r9`. They share CVE-2026-124747, a heap overflow in busybox `wget`. A fix existed (`1.38.0-r12`), but the base image tag had not been rebuilt with it yet. No application code had changed; a new CVE was published against the base image.

- **Diagnosis:** the run page only showed "Total: 3 (HIGH: 3)". The package list came from building the image locally and running the same pinned Trivy gate.
- **Fix:** `RUN apk upgrade --no-cache` after `FROM node:22-alpine` in both Dockerfiles (the Order Service shares the base image and would have failed next). Both images were rebuilt and passed the gate, with the packages now at `1.38.0-r13`.
- **Also:** `actions/checkout` and `actions/setup-node` were bumped to v7.0.1 and v7.2.0 (Node 24, still pinned to commit SHAs) to remove the Node 20 deprecation warning.
- **Lesson:** the gate can fail on a commit that changes nothing in the image, so a scheduled weekly rebuild is worth adding (section 9).

## 6. Phase C (partial) — Pod hardening in the chart

`helm/microservices/templates/_helpers.tpl` and `workloads.yaml` now set, for every service and singleton:

- Pod: `runAsNonRoot`, `runAsUser/Group: 1000`, `seccompProfile: RuntimeDefault`
- Container: `allowPrivilegeEscalation: false`, `readOnlyRootFilesystem: true`, `capabilities.drop: [ALL]`
- An `emptyDir` mounted at `/tmp`
- Default CPU/memory requests and a memory limit (`resources` in `values.yaml`, overridable per service)

Both images were run in Docker with these restrictions and served requests before the change was pushed. Dev pods in the cluster show the settings applied.

### 6.1 Prod release of the signed image

Prod is promoted separately, from the `production` branch, so it had stayed on a pre-Phase-B image. It was released in two steps:

1. The first release (`c557545e…`) brought the hardened chart and the Phase B image to prod. Both images were verified with cosign against the workflow identity before the tags were changed.
2. The first canary aborted: the latency AnalysisRun `http-p95-latency-ms` returned "no data" because `histogram_quantile` over Kong metrics is empty when no traffic series exists. The query in `analysis-templates.yaml` now ends with `or vector(0)`, and the canary passed on the retry.
3. After the busybox fix, the image `5d860b52…` was released the same way: cosign verification, then the two tags in `values-03-prod.yaml`. The canary ran 10 % → 50 % → 100 % with every AnalysisRun Successful and ended Healthy at step 9.

In prod, each service runs 3 pods as uid 1000 on the new image, with busybox at `1.38.0-r13`, and the Argo CD app is Synced and Healthy.

## 7. Repository changes at a glance

| Area | Added | Removed |
|---|---|---|
| Secrets | `argocd/14–16`, `external-secrets/`, `aws-mock/`, chart ExternalSecret and ServiceAccounts, `scripts/aws-mock-seed.sh`, `terraform/aws/` | `secrets/`, Sealed Secrets apps and scripts |
| CI | `.github/scripts/trivy.sh`, `.github/dependabot.yml`, rewritten workflow | `:latest` tag, unpinned actions |
| Images | Hardened Dockerfiles, `.dockerignore` | Node 18, root user, npm in runtime |
| Chart | Pod hardening, default resources | — |

## 8. Phases not completed

- **Kyverno (admission policies).** I wrote image-signature and pod-hardening policies in Audit mode. On this Minikube (6 GiB) the extra controllers pushed the cluster out of memory, so I removed Kyverno and kept the chart hardening. The policies are in Git history at commit `58d0898`. Note that Kyverno 1.20 no longer accepts the old `ClusterPolicy` kind; use the CEL-based policy kinds.
- **NetworkPolicies.** Not started. They need a CNI that enforces them, such as Calico.

## 9. Next steps

1. Re-add Kyverno in Audit mode once Minikube has more memory, then switch to Enforce after the reports are clean.
2. Add a scheduled (weekly) rebuild so a new base-image CVE is caught before it blocks a normal commit.
3. Upload Trivy results to the GitHub Security tab (SARIF) and add CodeQL; the repository is public, so both are free.
4. Apply the Terraform on a real account and verify Pod Identity, replication and rotation.
5. Add NetworkPolicies with Calico.
6. Move to deploy-by-digest, and replace the Docker Hub and GitHub tokens with scoped, expiring ones.
7. Fix the 17 report-only manifest misconfigurations.
