# POC-04 — Microservices CI/CD, Environment Promotion and GitOps

**Complete implementation and execution record**  
**Project:** Microservices  
**Repository:** https://github.com/rushi1209-svg/Microservices.git  
**Implementation environment:** Windows PowerShell, Docker Desktop, Minikube, Kubernetes and ArgoCD  
**Document date:** 11 December 2026

---

## 1. Executive summary

POC-4 extends the microservices project into a CI/CD and GitOps delivery workflow. The completed implementation includes automated API tests, Docker image publishing with commit-SHA tags, automatic Helm image-tag updates for DEV and STAGE, a separate reviewed promotion path for PROD, and ArgoCD applications for the environments.

The final observed state recorded during this work was:

- The canonical GitHub Actions workflow, `.github/workflows/docker-build-push.yaml`, was improved and promoted to `main`. The user confirmed that the resulting GitHub Actions run completed successfully.
- The workflow runs the User Service and Order Service test suites before image publication.
- Docker images are built and pushed to Docker Hub with both `latest` and the full Git commit SHA tags.
- DEV and STAGE Helm values are updated automatically with the SHA tag. The STAGE update validates one image tag per service and uses fetch/rebase/retry protection before pushing to `main`.
- PROD tracks the `production` branch, uses `values-03-prod.yaml`, deploys to namespace `prod`, and has ArgoCD automated sync with `prune: true` and `selfHeal: true`.
- A production promotion PR was merged. Afterward, `kubectl get applications -n argocd` showed all four Applications as `Synced` and `Healthy`.

This document distinguishes executed and observed work from items that still require a separate check. In particular, the exact GitHub ruleset targeting `production` and the complete set of branch-protection toggles were not shown in the command outputs shared during implementation and are therefore listed as verification items, not as proven facts.

## 2. Scope and objectives

The POC-4 objectives were to:

1. Add automated API testing for both microservices.
2. Make test success a prerequisite for image publication and environment promotion.
3. Build and publish Docker images using immutable commit-SHA tags.
4. Automatically update DEV and STAGE Helm values to the same tested image SHA.
5. Keep PROD promotion separate and subject to a GitHub pull-request review process.
6. Configure ArgoCD to reconcile each environment from its designated Git branch and Helm values file.
7. Enable PROD automated sync while preserving its production branch and namespace configuration.
8. Record verification commands, deployment status and recovery steps.

## 3. Project inventory and environment

### 3.1 Repository and services

| Item | Value |
|---|---|
| Git repository | `https://github.com/rushi1209-svg/Microservices.git` |
| Local project root | `C:\Users\emplo\OneDrive\Desktop\Microservices` |
| Main integration branch | `main` |
| Production GitOps branch | `production` |
| User Service directory | `User-service/` |
| User Service image | `rushi1209/user_service` |
| User Service container port | `3000` |
| Order Service directory | `Order-service/` |
| Order Service image | `rushi1209/order-service` |
| Order Service container port | `3001` |
| Helm chart path | `helm/microservices` |
| ArgoCD namespace | `argocd` |

### 3.2 Kubernetes and Helm configuration

The recorded service configuration uses two replicas for each service. User Service is exposed internally through a `ClusterIP` service with service port `80` targeting container port `3000`. Order Service is exposed through a `NodePort` service with service port `80` targeting container port `3001`.

The environment values files used by the Applications and workflow are:

| Environment | Values file | Destination namespace | Git revision |
|---|---|---|---|
| DEV | `values-01-dev.yaml` | `dev` | `main` |
| STAGE | `values-02-stage.yaml` | `stage` | `main` |
| PROD | `values-03-prod.yaml` | `prod` | `production` |

The Helm chart path for all three environments is `helm/microservices`.

### 3.3 Relevant repository layout

```text
Microservices/
├── .github/
│   └── workflows/
│       └── docker-build-push.yaml
├── User-service/
├── Order-service/
├── argocd/
│   ├── 01-microservices-dev.yaml
│   ├── 02-microservices-stage.yaml
│   └── 03-microservices-prod.yaml
└── helm/
    └── microservices/
        ├── Chart.yaml
        ├── values.yaml
        ├── values-01-dev.yaml
        ├── values-02-stage.yaml
        ├── values-03-prod.yaml
        └── templates/
```

The exact chart templates include the User Service and Order Service deployments and services, plus Helm helpers. The list above shows the principal files relevant to POC-4.

## 4. End-to-end architecture and release sequence

```text
Developer changes pushed to main
            |
            v
GitHub Actions workflow
  1. Checkout source
  2. Install service dependencies with npm ci
  3. Run User Service tests
  4. Run Order Service tests
            |
            v
Build and push Docker images
  - rushi1209/user_service:<commit-sha>
  - rushi1209/order-service:<commit-sha>
            |
            v
Update DEV Helm values and push to main
            |
            v
Update STAGE Helm values and push to main
  - service-specific tag validation
  - fetch / rebase / retry push
            |
            v
ArgoCD DEV and STAGE auto-sync
            |
            v
Review and approve production promotion PR
            |
            v
Merge production desired state to production branch
            |
            v
ArgoCD PROD detects production revision
            |
            v
Automated sync to namespace prod
```

**Promotion principle:** build the image once and promote the same SHA-tagged image through environments. DEV and STAGE are updated by the CI workflow. PROD is updated through the separately reviewed production promotion path; it is not automatically advanced by the DEV/STAGE job.

## 5. API test setup and execution

### 5.1 Test framework

Jest and Supertest were installed as development dependencies in both service directories. The service test command used was:

```json
{
  "scripts": {
    "test": "jest --runInBand"
  }
}
```

The recorded local test result was two passing tests for User Service and two passing tests for Order Service. The GitHub Actions workflow later ran the test job as part of the successful workflow execution reported by the user.

### 5.2 Why Docker was used for Node.js commands

The Windows workstation did not have a usable local Node/npm command for this work, so Node.js commands were run from the official Node container with each service directory mounted into `/app`.

Install test dependencies:

```powershell
docker run --rm -v "${PWD}/User-service:/app" -w /app node:22-bookworm npm install --save-dev jest supertest

docker run --rm -v "${PWD}/Order-service:/app" -w /app node:22-bookworm npm install --save-dev jest supertest
```

Run tests:

```powershell
docker run --rm -v "${PWD}/User-service:/app" -w /app node:22-bookworm npm test

docker run --rm -v "${PWD}/Order-service:/app" -w /app node:22-bookworm npm test
```

The service-specific `package.json` and `package-lock.json` files are used by CI. The root-level `package-lock.json` observed later contained an empty `packages` object and was not required by these service-level `npm ci` steps.

## 6. GitHub Actions workflow implementation

### 6.1 Canonical workflow

The canonical workflow is:

```text
.github/workflows/docker-build-push.yaml
```

An additional local file named `.github/workflows/build-test-promote.yml` appeared as untracked during Git cleanup. The intended configuration uses one canonical workflow to avoid duplicate CI runs and duplicate image promotion. The untracked duplicate was not staged in the two implementation commits described in this document.

### 6.2 Trigger and permissions

The workflow is configured to run on:

- pushes to `main` when files under `User-service/**`, `Order-service/**` or the workflow file itself change;
- manual execution through `workflow_dispatch`.

The workflow declares `contents: write` because the automation commits updated Helm values back to `main`. It uses a concurrency group to avoid overlapping image-promotion runs and sets `cancel-in-progress: false` so an in-progress promotion is not cancelled by a later run.

### 6.3 Test job

The `test` job runs on `ubuntu-latest` and:

1. Checks out the repository.
2. Sets up Node.js 22.
3. Enables npm caching based on the two service lockfiles.
4. Runs `npm ci` in `User-service`.
5. Runs `npm test` in `User-service`.
6. Runs `npm ci` in `Order-service`.
7. Runs `npm test` in `Order-service`.

### 6.4 Build-and-push job

The image job depends on the test job:

```yaml
build-and-push:
  needs: test
  runs-on: ubuntu-latest
```

Therefore, a failed test prevents this job from running. The job uses Docker Buildx, validates the `DOCKERHUB_USERNAME` and `DOCKERHUB_TOKEN` secrets, logs in to Docker Hub, and builds/pushes both services with `docker/build-push-action@v6`.

The published tags include:

```text
rushi1209/user_service:latest
rushi1209/user_service:<FULL_GIT_COMMIT_SHA>
rushi1209/order-service:latest
rushi1209/order-service:<FULL_GIT_COMMIT_SHA>
```

The full commit SHA is the release identifier referenced by the environment Helm values. The `latest` tag is retained as a convenience tag and should not replace the SHA tag in environment configuration.

### 6.5 DEV promotion

The DEV promotion step updates:

```text
helm/microservices/values-01-dev.yaml
```

The workflow reads the file and identifies the `userService` and `orderService` blocks. It changes only the `image.tag` field in each service block, then verifies that two service image tags were updated.

The DEV update is committed by `github-actions[bot]`. Before pushing, the workflow fetches the latest `origin/main`, rebases its commit onto the latest remote branch and retries a normal push up to five times. If a rebase conflict occurs, the job aborts the rebase and exits rather than overwriting remote work. No force-push is used.

### 6.6 STAGE promotion — improved in POC-4

The STAGE promotion job updates:

```text
helm/microservices/values-02-stage.yaml
```

The STAGE update was improved in two ways.

**Improvement A: service-specific validation.** The original generic regular-expression replacement was replaced with a block-aware update. The final script tracks the current top-level service and whether it is inside the `image:` block. It counts updates separately and requires exactly one tag per service:

```python
if updated != {"userService": 1, "orderService": 1}:
    raise SystemExit(
        f"Expected exactly one image tag per service. Found: {updated}"
    )
```

This prevents the update from succeeding if one service has a missing or duplicate image tag. The real STAGE values file was inspected and confirmed to contain the expected structure:

```yaml
userService:
  replicaCount: 2
  image:
    repository: rushi1209/user_service
    tag: "<GIT_SHA>"
    pullPolicy: IfNotPresent

orderService:
  replicaCount: 2
  image:
    repository: rushi1209/order-service
    tag: "<GIT_SHA>"
    pullPolicy: IfNotPresent
```

**Improvement B: safe push retry.** The STAGE job now follows the same concurrency-safe push pattern as DEV:

1. Commit the STAGE values change.
2. Fetch `origin/main`.
3. Rebase onto `origin/main`.
4. Attempt a normal push.
5. Retry up to five times if `main` advanced again.
6. Abort and fail if a rebase conflict occurs.

This removes the earlier direct-push-only behavior that could fail with a non-fast-forward rejection if `main` changed after checkout.

The STAGE job depends on `build-and-push`. Since `build-and-push` depends on `test`, a failed service test blocks both image publication and STAGE promotion.

### 6.7 Successful workflow execution

After the improved workflow was promoted to `main`, the user reported that GitHub Actions ran successfully. The user also reported that the environment pipeline was working. The exact Actions run ID, URL and final commit SHA deployed to DEV/STAGE were not included in the shared command output; those values can be added to a later evidence appendix from the GitHub Actions run page.

## 7. ArgoCD GitOps configuration

### 7.1 Applications

The cluster has these ArgoCD Applications in namespace `argocd`:

- `microservices-demo`
- `microservices-dev`
- `microservices-stage`
- `microservices-prod`

The final supplied command output was:

```text
NAME                  SYNC STATUS   HEALTH STATUS
microservices-demo    Synced        Healthy
microservices-dev     Synced        Healthy
microservices-prod    Synced        Healthy
microservices-stage   Synced        Healthy
```

### 7.2 DEV Application

The DEV Application manifest is:

```text
argocd/01-microservices-dev.yaml
```

The verified local manifest configuration uses:

| Field | Value |
|---|---|
| Application | `microservices-dev` |
| Git revision | `main` |
| Chart path | `helm/microservices` |
| Values file | `values-01-dev.yaml` |
| Destination namespace | `dev` |
| Automated sync | Enabled |
| Prune | `true` |
| Self-heal | `true` |
| Namespace creation | `CreateNamespace=true` |

### 7.3 STAGE Application

The STAGE Application manifest is:

```text
argocd/02-microservices-stage.yaml
```

The verified manifest configuration uses:

| Field | Value |
|---|---|
| Application | `microservices-stage` |
| Git revision | `main` |
| Chart path | `helm/microservices` |
| Values file | `values-02-stage.yaml` |
| Destination namespace | `stage` |
| Automated sync | Enabled |
| Prune | `true` |
| Self-heal | `true` |
| Namespace creation | `CreateNamespace=true` |

STAGE already had automated sync in the local manifest reviewed during the final implementation work, so it was not unnecessarily changed in the final PROD-manifest commit.

### 7.4 PROD Application — final verified configuration

The PROD Application manifest is:

```text
argocd/03-microservices-prod.yaml
```

The final intended and live-verified configuration is:

| Field | Value |
|---|---|
| Application | `microservices-prod` |
| Git revision | `production` |
| Chart path | `helm/microservices` |
| Values file | `values-03-prod.yaml` |
| Destination namespace | `prod` |
| Automated sync | Enabled |
| Prune | `true` |
| Self-heal | `true` |
| Namespace creation | `CreateNamespace=true` |

The final relevant manifest structure is:

```yaml
spec:
  source:
    repoURL: https://github.com/rushi1209-svg/Microservices.git
    targetRevision: production
    path: helm/microservices
    helm:
      valueFiles:
        - values-03-prod.yaml
  destination:
    server: https://kubernetes.default.svc
    namespace: prod
  syncPolicy:
    automated:
      prune: true
      selfHeal: true
    syncOptions:
      - CreateNamespace=true
```

The live configuration was confirmed with:

```powershell
kubectl describe application microservices-prod -n argocd
```

The supplied output showed `Target Revision: production`, `values-03-prod.yaml`, namespace `prod`, `Automated: Prune: true`, `Self Heal: true`, and `CreateNamespace=true`. It also reported `Healthy` and `Synced`.

**Behavior:** changes must first reach the `production` branch. ArgoCD then detects the new tracked revision and automatically reconciles the PROD namespace. `prune` removes managed resources that are removed from desired Git state during sync. `selfHeal` reconciles managed resources that drift from the desired state in Git. ArgoCD automation does not approve a GitHub PR; review and branch protection remain separate controls.

## 8. Production promotion and Git pull request procedure

PROD promotion was kept separate from the automatic DEV/STAGE path. The production values change is reviewed through a pull request and merged to the `production` branch. Because the PROD Application tracks `production`, a merge to `main` alone does not trigger the PROD Application.

The production manifest update changed:

```diff
- targetRevision: main
+ targetRevision: production
```

The `automated` section with `prune: true` and `selfHeal: true` was retained, and `CreateNamespace=true` indentation was standardized.

The following implementation commits were created on `promote-stage-to-prod` and pushed:

| Commit | Message |
|---|---|
| `b505d6f` | `Improve STAGE promotion and push retry handling` |
| `2363c4e` | `Align PROD ArgoCD with production branch and auto-sync` |

The promotion branch was pushed successfully, and a GitHub pull request was merged. After the merge, the four ArgoCD Applications were again reported `Synced` and `Healthy`.

A separate PR was then used to promote the workflow improvement to `main`, since the workflow is triggered by pushes to `main`. The user confirmed that GitHub Actions ran successfully after this promotion. The exact PR number and merge commit for this second promotion were not captured in the supplied logs.

## 9. Git workflow and recovery steps performed

### 9.1 Non-fast-forward push rejection

An initial push to `main` was rejected because local `main` was behind `origin/main`. The later work was on `promote-stage-to-prod`, so it was important to integrate that branch with its matching remote branch rather than pulling `main` into it.

The correct general syntax is:

```powershell
git pull --rebase origin main
```

There must be a space between `origin` and `main`. The attempted forms `origin\main` and `main` as the remote argument failed because Git interpreted them as invalid repository names.

### 9.2 Branch divergence investigation

The following commands were used:

```powershell
git branch --show-current
git status
git fetch origin
git branch -vv
git log --oneline --decorate --graph --all -15
git log --oneline --left-right HEAD...origin/promote-stage-to-prod
```

The local `promote-stage-to-prod` branch had diverged from `origin/promote-stage-to-prod`. The comparison showed five local-only commits and one remote-only commit at that point.

### 9.3 Stash and rebase

The untracked files were backed up before the rebase:

```powershell
git stash push -u -m "Backup files before promotion branch rebase"
git stash list
git stash show --stat --include-untracked "stash@{0}"
git status --short
```

Git warned that it could not remove `helm/microservices/charts/` because of a Windows permission issue. The stash was nevertheless created, and the four untracked files were visible in `git stash show --stat --include-untracked`. The working tree was clean afterward.

The matching remote branch was then rebased:

```powershell
git rebase origin/promote-stage-to-prod
```

Git skipped commit `2b40887` because it detected that the patch had already been applied, then reported that the rebase completed successfully. The untracked files were restored without deleting the backup stash:

```powershell
git stash apply "stash@{0}"
```

Using `apply` rather than `pop` preserved the stash until the restored files were verified.

### 9.4 Separate commits and push

The STAGE workflow changes and PROD Application manifest change were committed separately. The promotion branch was pushed normally, without force:

```powershell
git push origin promote-stage-to-prod
```

The push succeeded from `b505d6f` to `2363c4e`, and the local branch reported that it was up to date with `origin/promote-stage-to-prod`.

### 9.5 Separate workflow promotion to main

To avoid merging all production-specific commits into `main`, the workflow change was promoted separately using a branch based on the latest `origin/main` and cherry-picking the workflow improvement commit. The resulting PR targeted `main`. This kept the production ArgoCD branch/values configuration separate from the integration workflow change. The user later confirmed that the GitHub Actions run succeeded.

## 10. Windows workstation constraints and workarounds

The workstation used Windows PowerShell. During the project:

- `kubectl` worked from PowerShell.
- Local `helm.exe` and `argocd.exe` were blocked by application-control/code-integrity policy.
- Helm commands were therefore run through a Docker container when needed, for example:

```powershell
docker run --rm alpine/helm:latest version
```

- Node.js/npm work was run through `node:22-bookworm` containers with service directories mounted into `/app`.
- PowerShell inline JSON patch attempts against the ArgoCD Application returned `BadRequest: invalid JSON patch`. The reliable correction was made by editing the Application YAML with:

```powershell
kubectl edit application microservices-prod -n argocd
```

and changing only the `syncPolicy` section while preserving the source and destination fields.

## 11. Troubleshooting record

### 11.1 ArgoCD repository DNS issue

An earlier sync attempt reported a DNS resolution failure while ArgoCD attempted to access GitHub:

```text
failed to list refs ... lookup github.com on 10.96.0.10:53:
server misbehaving
```

This indicated a DNS resolution problem from the cluster, not necessarily a Helm rendering, Docker image or application test failure. The later supplied Application status was healthy and synced. If the DNS issue recurs, collect diagnostics before changing cluster DNS configuration:

```powershell
kubectl get pods -n argocd
kubectl get pods -n kube-system
kubectl get deployment coredns -n kube-system
kubectl logs -n kube-system deployment/coredns --tail=100
kubectl logs -n argocd deployment/argocd-repo-server --tail=100
```

### 11.2 PowerShell patch syntax

The attempted inline JSON patch commands returned `invalid JSON patch`. Rather than repeatedly changing quoting, the Application was edited with `kubectl edit`, and the resulting live YAML was verified with `kubectl describe`.

### 11.3 Non-fast-forward push

When Git rejected a push, the resolution was to fetch the matching remote branch, inspect divergence, rebase local work on that remote branch and push normally. Force-push was not used.

### 11.4 Windows permission warning during stash

Git could not remove `helm/microservices/charts/` during stash cleanup and returned `Permission denied`. The stash itself was confirmed to contain the four untracked files. The document does not claim that the directory was deleted or that the underlying Windows file lock was diagnosed.

## 12. Final verification commands

Run these from the project root when repeating the verification.

### Git repository

```powershell
git status
git branch --show-current
git fetch origin
git log --oneline --decorate -10
```

### GitHub Actions

Open the repository Actions page and confirm that the latest workflow run has successful test, build, DEV and STAGE jobs:

`https://github.com/rushi1209-svg/Microservices/actions`

### ArgoCD Applications

```powershell
kubectl get applications -n argocd
kubectl describe application microservices-dev -n argocd
kubectl describe application microservices-stage -n argocd
kubectl describe application microservices-prod -n argocd
```

### Image tags in Helm values

```powershell
Get-Content .\helm\microservices\values-01-dev.yaml
Get-Content .\helm\microservices\values-02-stage.yaml
Get-Content .\helm\microservices\values-03-prod.yaml
```

Compare the two service image tags within each environment. DEV and STAGE should reflect the SHA published by the successful CI run. PROD should remain on the approved production SHA until the next production promotion is reviewed and merged.

### Kubernetes workloads

```powershell
kubectl get deployments,pods,services -n dev
kubectl get deployments,pods,services -n stage
kubectl get deployments,pods,services -n prod
```

Check ready replicas and the image tags shown by the deployments.

## 13. Final status and remaining verification

### 13.1 Completed and verified during the project

- Jest/Supertest tests were added for both services; the recorded local result was two passing tests per service.
- GitHub Actions includes the two service test suites and makes image publishing depend on test success.
- Docker images are built and published with commit-SHA tags, with `latest` retained as an additional tag.
- DEV Helm values are updated automatically by the workflow.
- STAGE Helm values use service-specific tag updates, validate exactly one image tag per service, and use fetch/rebase/retry protection before pushing.
- PROD Application tracks `production`, uses `values-03-prod.yaml`, deploys to namespace `prod`, and has automated sync with prune and self-heal enabled.
- The production promotion PR was merged.
- The workflow improvement was promoted to `main`; the user confirmed the resulting GitHub Actions run succeeded.
- The latest supplied ArgoCD listing showed `microservices-demo`, `microservices-dev`, `microservices-stage` and `microservices-prod` all `Synced` and `Healthy`.

### 13.2 Items to verify separately before calling the platform fully governed

1. **GitHub branch rulesets:** Confirm the active production approval ruleset explicitly targets `production`, and check the required approvals, status checks, conversation resolution, force-push restrictions and bypass actors. The exact live ruleset settings were not shown in the execution outputs.
2. **Actions bot write permission:** Confirm the repository rules allow the workflow's `GITHUB_TOKEN`/Actions bot to push Helm values to `main`. A successful Actions run was reported; keep the relevant run URL as evidence.
3. **Repository cleanup:** Earlier `git status` output showed these untracked files:
   - `.github/workflows/build-test-promote.yml` (possible duplicate workflow; do not commit unless intentionally adopted)
   - root `package-lock.json` (empty root lockfile; service-specific lockfiles are used by CI)
   - `prod-branch-patch.yaml`
   - `stage-sync-patch.yaml`

   Inspect each before deleting or committing. The four files were not part of the two implementation commits recorded above.
4. **Capture final evidence:** Save the successful GitHub Actions run URL, merged PR URLs and final DEV/STAGE/PROD deployed image SHAs in the project evidence folder.
5. **Re-run service tests when needed:** The recorded two-test local result is from the earlier test setup; use the Docker-based commands in Section 5 to reproduce it on the Windows workstation.

## 14. Conclusion

POC-4 delivered an automated CI/CD and GitOps workflow for the User Service and Order Service. Service tests gate image publication, Docker images are versioned with commit SHAs, DEV and STAGE Helm values are promoted automatically, and PROD is kept behind a separately reviewed production promotion. ArgoCD reconciles environment state from Git, and PROD automated sync is enabled against the dedicated `production` branch.

The final user-reported GitHub Actions run succeeded, and the final supplied ArgoCD status showed all four Applications as `Synced` and `Healthy`. The remaining work is operational governance and evidence capture: verify the exact GitHub ruleset settings for `production`, retain the successful CI run and PR references, and clean up the leftover untracked temporary files after inspection.
