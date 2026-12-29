# CI/CD pipeline

How a change gets from a pull request to a running environment. Argo CD does the
deploying: the pipeline only builds images and edits image tags in Git.

```
pull request ──► pr-checks.yaml        tests, secret/dependency scan, helm render, script syntax
                      │ merge to main (User-service/ or Order-service/ changed)
                      ▼
               docker-build-push.yaml  test ► repo-scan ► build ► image scan (gate) ► push
                                       ► SBOM ► cosign sign ► DEV tag commit ► STAGE tag commit
                                                                    │ Argo CD syncs dev / stage
git tag vX.Y.Z ──► prod-release.yaml   preflight ► verify signature ► stage smoke ► manual approval
                                       ► promote prod ► verify prod ► release ► notify

processor repos ─► update-processor-tag.yaml   writes the processor image tag into its DEV values
```

## Workflows

| File | Trigger | What it does |
|---|---|---|
| `pr-checks.yaml` | every pull request | Read-only checks: API tests, Trivy secret/lockfile gate, `helm lint` + `helm template` for both charts with every values file, syntax check of `.github/scripts`. Never pushes or deploys. |
| `docker-build-push.yaml` | push to `main` touching `User-service/`, `Order-service/` or the workflow itself; manual | Tests and scans, builds both images, blocks on fixable HIGH/CRITICAL image vulnerabilities, pushes `:<commit-sha>` only (no `latest`), attaches an SBOM, signs by digest (keyless cosign), then commits the new tag to the DEV and STAGE values. |
| `prod-release.yaml` | `vX.Y.Z` tag; manual (optional rollback SHA) | Draft production pipeline: verifies the image signature, smoke-tests STAGE on a self-hosted `minikube` runner, waits for approval in the `production` environment, promotes, verifies, releases. Read the setup checklist at the top of the file before first use. |
| `update-processor-tag.yaml` | `repository_dispatch` `processor-image-built`; manual | The four processors are built in other repos. They call this to set their DEV image tag (see the curl example in the file). |

## Scripts (`.github/scripts`)

| Script | Purpose |
|---|---|
| `set-image-tag.py` | Sets the user/order service image tags in a Helm values file. |
| `set-processor-tag.sh` | Sets `image.tag` in a processor values file. |
| `push-tag-update.sh` | Applies one of the two setters on the latest `main`, commits and pushes, retrying up to 5 times. |
| `trivy.sh` | Runs Trivy from a digest-pinned container image (`fs`, `config` or `image`; `gate` fails the job, `report` does not). |

Both setters only accept a full 40-character commit SHA, so a mutable tag such as
`latest` cannot reach a values file.

## Rules the pipeline relies on

- **Tags are immutable.** Images are tagged with the commit SHA only.
- **Only the pipeline edits `helm/*/values-*dev*.yaml` and `values-02-stage.yaml` tags.**
  Do not hand-edit image tags; the next run overwrites them.
- **The tag-writing jobs share one concurrency group** (`microservices-main-image-update`),
  so two of them never push to `main` at once. Each push attempt resets to the latest
  `main` and re-applies the edit instead of rebasing, so it cannot conflict.
- **Actions are pinned to commit SHAs.** Dependabot proposes updates weekly
  (`ci`, `docker` and `deps` PR prefixes). Re-resolve a pin with
  `git ls-remote <repo> 'refs/tags/<tag>^{}'`.
- **Scripts run on Linux and must be LF.** `.gitattributes` enforces it.

## Required repository secrets

`DOCKERHUB_USERNAME`, `DOCKERHUB_TOKEN` (build and push). The processor repos need a
fine-grained token limited to this repository (Contents: read and write) to call
`update-processor-tag.yaml`.
