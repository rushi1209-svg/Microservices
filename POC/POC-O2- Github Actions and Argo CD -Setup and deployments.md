# POC 02: CI/CD Automation and GitOps Deployment Using GitHub Actions, Helm and Argo CD

Continuation of POC 01: Microservices Deployment Using Docker and Kubernetes (Minikube)

**Project:** Microservices  
**GitHub Repository:** https://github.com/rushi1209-svg/Microservices.git  
**Branch:** `main`  
**Platform:** Windows PowerShell, Docker Desktop, Minikube  
**Application:** User Service and Order Service

## 1. Project Overview

### 1.1 Introduction

This Proof of Concept continues the microservices application established in POC 01. It adds automated image build and publishing, Helm-based Kubernetes packaging, and GitOps-based continuous delivery.

GitHub Actions automates image builds and publishing. Docker Hub stores the images. Helm manages Kubernetes Deployments and Services using configurable values. Argo CD monitors the Git repository and reconciles the Minikube cluster with the Helm chart stored in Git.

- User Service: `User-service/`; image repository `rushi1209/user_service`.
- Order Service: `Order-service/`; image repository `rushi1209/order-service`.

### 1.2 Project Objectives

- Configure GitHub Actions for automated CI.
- Build and push both microservice images.
- Push `latest` and full Git commit-SHA tags.
- Update both image tags in `helm/microservices/values.yaml`.
- Commit and push Helm changes to `main`.
- Package both microservices in a Helm chart.
- Configure Argo CD to monitor `helm/microservices`.
- Enable automated synchronization, pruning and self-healing.
- Verify Deployments, Pods, Services, image versions and Argo CD health.

### 1.3 Technologies Used

| Technology | Purpose |
|---|---|
| Git / GitHub | Source and deployment configuration control |
| GitHub Actions | CI workflow automation |
| Docker / Docker Desktop | Container build and runtime |
| Docker Buildx | Image build capability |
| Docker Hub | Image registry |
| Kubernetes | Container orchestration |
| Minikube | Local Kubernetes cluster |
| kubectl | Kubernetes CLI |
| Helm | Kubernetes chart packaging and templating |
| Argo CD | GitOps continuous delivery |
| PowerShell | Windows command execution |

## 2. Project Architecture

### 2.1 Architecture Components

1. Developer and GitHub repository
2. GitHub Actions workflow
3. Docker Buildx image builds
4. Docker Hub repositories and image tags
5. Helm chart
6. Argo CD Application
7. Minikube Kubernetes cluster
8. User Service and Order Service Deployments, Pods and Services

### 2.2 Architecture Flow

```text
Developer changes source code
           |
           v
     Git push to main
           |
           v
    GitHub Actions
       /       \
      v         v
 Build User   Build Order
    image       image
      |          |
      v          v
 Push latest + commit-SHA tags
           |
           v
 Update helm/microservices/values.yaml
           |
           v
 Commit and push Helm values to main
           |
           v
         Argo CD
  watches main / helm/microservices
           |
           v
       Render Helm
           |
           v
   Automated synchronization
           |
           v
     Minikube Kubernetes
        /          \
       v            v
 User Deployment  Order Deployment
      Pods             Pods
       |                |
 User Service      Order Service
```

**Important:** Argo CD does not monitor Docker Hub for changed tags. GitHub Actions updates the image tag values in Git. Argo CD detects that Git commit and deploys the newly declared versions.

## 3. Prerequisites

- Windows and PowerShell.
- Docker Desktop installed and running.
- Minikube running with Docker as its driver.
- kubectl configured for Minikube.
- Git and the Microservices repository.
- GitHub Actions secrets configured.
- Docker Hub repositories for both services.
- Argo CD installed in Minikube.
- Helm chart committed to Git.

### 3.1 Verify environment

```powershell
docker version
minikube status
kubectl version --client
kubectl get nodes
```

The Minikube node should report `Ready`.

### 3.2 Verify repository

```powershell
Set-Location C:\Users\emplo\OneDrive\Desktop\Microservices
git branch --show-current
git status
```

The active project branch is `main`.

## 4. Project Repository Structure

```text
Microservices/
├── .github/
│   └── workflows/
│       └── docker-build-push.yaml
├── argocd/
│   └── application.yaml
├── helm/
│   └── microservices/
│       ├── Chart.yaml
│       ├── .helmignore
│       ├── values.yaml
│       └── templates/
│           ├── _helpers.tpl
│           ├── user-deployment.yaml
│           ├── user-service.yaml
│           ├── order-deployment.yaml
│           └── order-service.yaml
├── k8s/
│   ├── user-deployment.yaml
│   ├── user-service.yaml
│   ├── order-deployment.yaml
│   └── order-service.yaml
├── User-service/
│   ├── app.js
│   ├── Dockerfile
│   └── package.json
└── Order-service/
    ├── app.js
    ├── Dockerfile
    └── package.json
```

The `k8s/` directory contains raw Kubernetes manifests from the earlier deployment workflow. The Argo CD Application in this POC monitors `helm/microservices`.

## 5. GitHub Actions CI Workflow

### 5.1 Workflow file

Path: `.github/workflows/docker-build-push.yaml`

### 5.2 Complete workflow

```yaml
name: Build and Push Microservices Images

on:
  push:
    branches:
      - main
    paths:
      - 'User-service/**'
      - 'Order-service/**'
      - '.github/workflows/docker-build-push.yaml'

  workflow_dispatch:

permissions:
  contents: write

jobs:
  build-and-push:
    runs-on: ubuntu-latest

    steps:
      - name: Checkout Repository
        uses: actions/checkout@v4

      - name: Set up Docker Buildx
        uses: docker/setup-buildx-action@v3

      - name: Verify Docker Hub Secrets
        env:
          DOCKERHUB_USERNAME: ${{ secrets.DOCKERHUB_USERNAME }}
          DOCKERHUB_TOKEN: ${{ secrets.DOCKERHUB_TOKEN }}
        run: |
          if [ -z "$DOCKERHUB_USERNAME" ]; then
            echo "ERROR: DOCKERHUB_USERNAME is missing"
            exit 1
          fi

          if [ -z "$DOCKERHUB_TOKEN" ]; then
            echo "ERROR: DOCKERHUB_TOKEN is missing"
            exit 1
          fi

          echo "Docker Hub secrets found."

      - name: Login to Docker Hub
        uses: docker/login-action@v3
        with:
          username: ${{ secrets.DOCKERHUB_USERNAME }}
          password: ${{ secrets.DOCKERHUB_TOKEN }}

      - name: Build and Push User Service
        uses: docker/build-push-action@v6
        with:
          context: ./User-service
          push: true
          tags: |
            ${{ secrets.DOCKERHUB_USERNAME }}/user_service:latest
            ${{ secrets.DOCKERHUB_USERNAME }}/user_service:${{ github.sha }}

      - name: Build and Push Order Service
        uses: docker/build-push-action@v6
        with:
          context: ./Order-service
          push: true
          tags: |
            ${{ secrets.DOCKERHUB_USERNAME }}/order-service:latest
            ${{ secrets.DOCKERHUB_USERNAME }}/order-service:${{ github.sha }}

      - name: Update Helm Image Tags
        env:
          IMAGE_TAG: ${{ github.sha }}
        run: |
          echo "Updating Helm values.yaml..."

          TAG_COUNT=$(grep -c '^    tag:' helm/microservices/values.yaml)

          if [ "$TAG_COUNT" -ne 2 ]; then
            echo "ERROR: Expected exactly 2 image tag entries"
            exit 1
          fi

          sed -i -E "s|^    tag: .*|    tag: ${IMAGE_TAG}|" helm/microservices/values.yaml

          echo "Updated Helm image tags:"
          grep -n '    tag:' helm/microservices/values.yaml

      - name: Commit and Push Helm Changes
        run: |
          git config --global user.name "github-actions[bot]"
          git config --global user.email "41898282+github-actions[bot]@users.noreply.github.com"

          git add helm/microservices/values.yaml

          if git diff --cached --quiet; then
            echo "No Helm changes detected"
          else
            git commit -m "Update Helm image tags to ${{ github.sha }}"
            git push origin HEAD:main
          fi
```

### 5.3 Trigger configuration

| Configuration | Explanation |
|---|---|
| `push` | Starts on a Git push event. |
| `branches: main` | Only pushes to `main` are considered. |
| `User-service/**` | User Service source changes trigger the workflow. |
| `Order-service/**` | Order Service source changes trigger the workflow. |
| Workflow YAML path | Workflow-file changes trigger a run. |
| `workflow_dispatch` | Enables manual execution. |

A push that changes only `helm/`, `k8s/` or `argocd/` does not match the current push path filter.

### 5.4 Workflow permissions

```yaml
permissions:
  contents: write
```

This allows the workflow's `GITHUB_TOKEN` to push the generated Helm values commit, subject to repository settings and branch protection.

### 5.5 GitHub Actions secrets

Configure under **GitHub repository → Settings → Secrets and variables → Actions**:

| Secret | Value |
|---|---|
| `DOCKERHUB_USERNAME` | `rushi1209` |
| `DOCKERHUB_TOKEN` | Docker Hub access token with push permission |

Never commit or disclose the actual token. Revoke and replace an exposed credential.

### 5.6 Workflow steps

1. Checkout Repository — checks out source code.
2. Set up Docker Buildx — prepares the image builder.
3. Verify Docker Hub Secrets — validates required secrets exist.
4. Login to Docker Hub — authenticates using the secrets.
5. Build and Push User Service — builds from `./User-service` and pushes two tags.
6. Build and Push Order Service — builds from `./Order-service` and pushes two tags.
7. Update Helm Image Tags — checks for exactly two tag entries and replaces them with `github.sha`.
8. Commit and Push Helm Changes — commits the changed values file and pushes to `main`.

### 5.7 Image names and tags

| Service | Latest image | Commit-specific image |
|---|---|---|
| User Service | `rushi1209/user_service:latest` | `rushi1209/user_service:<full-git-sha>` |
| Order Service | `rushi1209/order-service:latest` | `rushi1209/order-service:<full-git-sha>` |

The workflow builds both images on every qualifying run, even when only one service folder changes.

### 5.8 Helm tag update logic

```bash
TAG_COUNT=$(grep -c '^    tag:' helm/microservices/values.yaml)

if [ "$TAG_COUNT" -ne 2 ]; then
  echo "ERROR: Expected exactly 2 image tag entries"
  exit 1
fi

sed -i -E "s|^    tag: .*|    tag: ${IMAGE_TAG}|" helm/microservices/values.yaml
```

`grep -c` counts matching tag lines. The job expects two. `sed -i` replaces both values in place.

### 5.9 Bot commit

```bash
git add helm/microservices/values.yaml

if git diff --cached --quiet; then
  echo "No Helm changes detected"
else
  git commit -m "Update Helm image tags to <source-commit-sha>"
  git push origin HEAD:main
fi
```

The workflow stages only the Helm values file. Its push path filter does not include `helm/**`, so a values-only bot commit does not match the source push filter.

## 6. Dockerfiles and Docker Hub

### 6.1 User Service Dockerfile

File: `User-service/Dockerfile`

```dockerfile
FROM node:18-alpine
WORKDIR /app
COPY package*.json ./
RUN npm install
COPY . .
EXPOSE 3000
CMD ["node", "app.js"]
```

| Instruction | Description |
|---|---|
| `FROM node:18-alpine` | Node.js 18 Alpine base image. |
| `WORKDIR /app` | Sets container working directory. |
| `COPY package*.json ./` | Copies package metadata. |
| `RUN npm install` | Installs dependencies. |
| `COPY . .` | Copies application source. |
| `EXPOSE 3000` | Documents User Service port. |
| `CMD` | Starts `app.js`. |

### 6.2 Order Service Dockerfile

File: `Order-service/Dockerfile`

```dockerfile
FROM node:18-alpine
WORKDIR /app
COPY package*.json ./
RUN npm install
COPY . .
EXPOSE 3001
CMD ["node", "app.js"]
```

The Order Service follows the same container build pattern and documents port `3001`.

### 6.3 Verify Docker Hub images

```powershell
docker pull rushi1209/user_service:latest
docker pull rushi1209/order-service:latest
docker images
```

The repositories are `rushi1209/user_service` and `rushi1209/order-service`.

## 7. Helm Chart Configuration

### 7.1 Helm introduction

Helm packages Kubernetes resource templates and configuration values. The chart in this project contains the Deployments and Services for both microservices.

### 7.2 Chart structure

```text
helm/microservices/
├── Chart.yaml
├── .helmignore
├── values.yaml
└── templates/
    ├── _helpers.tpl
    ├── user-deployment.yaml
    ├── user-service.yaml
    ├── order-deployment.yaml
    └── order-service.yaml
```

### 7.3 Chart.yaml

`Chart.yaml` contains chart metadata. The following is a representative metadata manifest; preserve the version and appVersion values already committed in the project if they differ.

```yaml
apiVersion: v2
name: microservices
description: Helm chart for User Service and Order Service
type: application
version: 0.1.0
appVersion: "1.0.0"
```

- `apiVersion`: Helm chart API version.
- `name`: chart name.
- `description`: chart purpose.
- `type`: application chart.
- `version`: Helm chart package version.
- `appVersion`: application metadata; it is not the image tag updated by the workflow.

### 7.4 values.yaml

File: `helm/microservices/values.yaml`

The current structure is shown below. The tag values are placeholders in this document; the actual repository contains the full SHA written by GitHub Actions.

```yaml
userService:
  replicaCount: 2
  image:
    repository: rushi1209/user_service
    tag: <full-commit-sha-written-by-workflow>
    pullPolicy: Always
  containerPort: 3000
  service:
    type: ClusterIP
    port: 80
    targetPort: 3000

orderService:
  replicaCount: 2
  image:
    repository: rushi1209/order-service
    tag: <full-commit-sha-written-by-workflow>
    pullPolicy: Always
  containerPort: 3001
  service:
    type: NodePort
    port: 80
    targetPort: 3001
```

| Field | User Service | Order Service | Purpose |
|---|---|---|---|
| `replicaCount` | 2 | 2 | Desired Pod replicas. |
| `image.repository` | `rushi1209/user_service` | `rushi1209/order-service` | Docker Hub repository. |
| `image.tag` | Full SHA | Full SHA | Image version. |
| `image.pullPolicy` | Always | Always | Registry check when starting containers. |
| `containerPort` | 3000 | 3001 | Application container port. |
| `service.type` | ClusterIP | NodePort | Service exposure type. |
| `service.port` | 80 | 80 | Service port. |
| `service.targetPort` | 3000 | 3001 | Container destination port. |

### 7.5 User Service Deployment template

File: `templates/user-deployment.yaml`

The following is a template reference showing the value bindings required by the chart:

```yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  name: user-service
spec:
  replicas: {{ .Values.userService.replicaCount }}
  selector:
    matchLabels:
      app: user-service
  template:
    metadata:
      labels:
        app: user-service
    spec:
      containers:
        - name: user-service
          image: "{{ .Values.userService.image.repository }}:{{ .Values.userService.image.tag }}"
          imagePullPolicy: {{ .Values.userService.image.pullPolicy }}
          ports:
            - containerPort: {{ .Values.userService.containerPort }}
```

The Deployment reads the replica count, image repository, image tag, pull policy and container port from `values.yaml`. The selector and Pod template labels must match.

### 7.6 User Service Service template

File: `templates/user-service.yaml`

```yaml
apiVersion: v1
kind: Service
metadata:
  name: user-service
spec:
  type: {{ .Values.userService.service.type }}
  selector:
    app: user-service
  ports:
    - protocol: TCP
      port: {{ .Values.userService.service.port }}
      targetPort: {{ .Values.userService.service.targetPort }}
```

This Service selects User Service Pods, exposes port 80 inside the cluster and forwards traffic to container port 3000. Its configured type is ClusterIP.

### 7.7 Order Service Deployment template

File: `templates/order-deployment.yaml`

```yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  name: order-service
spec:
  replicas: {{ .Values.orderService.replicaCount }}
  selector:
    matchLabels:
      app: order-service
  template:
    metadata:
      labels:
        app: order-service
    spec:
      containers:
        - name: order-service
          image: "{{ .Values.orderService.image.repository }}:{{ .Values.orderService.image.tag }}"
          imagePullPolicy: {{ .Values.orderService.image.pullPolicy }}
          ports:
            - containerPort: {{ .Values.orderService.containerPort }}
```

This Deployment reads the Order Service settings from the `orderService` section of `values.yaml`. The application container port is 3001.

### 7.8 Order Service Service template

File: `templates/order-service.yaml`

```yaml
apiVersion: v1
kind: Service
metadata:
  name: order-service
spec:
  type: {{ .Values.orderService.service.type }}
  selector:
    app: order-service
  ports:
    - protocol: TCP
      port: {{ .Values.orderService.service.port }}
      targetPort: {{ .Values.orderService.service.targetPort }}
```

This Service selects Order Service Pods, exposes port 80 and forwards traffic to container port 3001. Its configured type is NodePort.

### 7.9 `_helpers.tpl`

This file contains reusable Helm helper definitions for consistent resource names and labels. Retain the definitions committed in the project. Templates can use helpers with Helm's `include` function.

### 7.10 Validate and render Helm chart

The local `helm.exe` was blocked by Windows Application Control. Helm was run using Docker instead:

```powershell
docker run --rm -v "${PWD}:/apps" -w /apps alpine/helm:latest lint helm/microservices

docker run --rm -v "${PWD}:/apps" -w /apps alpine/helm:latest template microservices helm/microservices
```

`helm lint` checks chart validity. `helm template` renders Kubernetes resources locally without installing them.

## 8. Argo CD Installation

### 8.1 Create namespace

```powershell
kubectl create namespace argocd
```

### 8.2 Install Argo CD

```powershell
kubectl apply -n argocd -f https://raw.githubusercontent.com/argoproj/argo-cd/stable/manifests/install.yaml
```

### 8.3 Verify components

```powershell
kubectl get pods -n argocd
kubectl get services -n argocd
```

Wait for required Pods to become Ready.

### 8.4 Access dashboard

```powershell
kubectl port-forward svc/argocd-server -n argocd 8080:443
```

Keep the command running and open `https://localhost:8080`.

### 8.5 Retrieve initial admin password

```powershell
$secret = kubectl get secret argocd-initial-admin-secret -n argocd -o jsonpath="{.data.password}"
[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($secret))
```

Username: `admin`. Change the initial password after login. Do not store it in Git.

## 9. Argo CD Application Configuration

### 9.1 Application settings

| Setting | Value |
|---|---|
| Application | `microservices-demo` |
| Namespace | `argocd` |
| Project | `default` |
| Repository | `https://github.com/rushi1209-svg/Microservices.git` |
| Target revision | `main` |
| Source path | `helm/microservices` |
| Destination server | `https://kubernetes.default.svc` |
| Destination namespace | `default` |
| Source type | Helm |

### 9.2 Application manifest

File: `argocd/application.yaml`

```yaml
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
  name: microservices-demo
  namespace: argocd
spec:
  project: default
  source:
    repoURL: https://github.com/rushi1209-svg/Microservices.git
    targetRevision: main
    path: helm/microservices
  destination:
    server: https://kubernetes.default.svc
    namespace: default
  syncPolicy:
    automated:
      prune: true
      selfHeal: true
```

| Field | Description |
|---|---|
| `apiVersion` | Argo CD Application API version. |
| `kind` | Declares an Application resource. |
| `metadata.name` | Application name. |
| `metadata.namespace` | Namespace containing the Application object. |
| `spec.project` | Argo CD project. |
| `source.repoURL` | Git repository. |
| `source.targetRevision` | Branch to monitor. |
| `source.path` | Helm chart path. |
| `destination.server` | Kubernetes API server. |
| `destination.namespace` | Namespace receiving chart resources. |
| `automated.prune` | Deletes managed resources removed from desired chart output. |
| `automated.selfHeal` | Reconciles supported live drift back to Git desired state. |

Apply and inspect:

```powershell
kubectl apply -f .\argocd\application.yaml
kubectl get application microservices-demo -n argocd
kubectl describe application microservices-demo -n argocd
```

The source path must be `helm/microservices`.

## 10. Argo CD Synchronization and GitOps

### 10.1 Synchronization

Argo CD compares the desired configuration rendered from Git with the live Kubernetes resources and applies the required changes.

### 10.2 Automated sync

Automated sync allows Argo CD to apply detected Git changes without requiring a manual click in the dashboard.

### 10.3 Pruning

`prune: true` allows Argo CD to delete managed resources that are no longer part of the desired rendered configuration.

### 10.4 Self-healing

`selfHeal: true` allows Argo CD to correct supported live changes that differ from Git.

### 10.5 Sync and health status

| Status | Meaning |
|---|---|
| Synced | Live managed resources match desired Git configuration. |
| OutOfSync | A difference exists between desired and live state. |
| Healthy | Argo CD considers the resources healthy. |
| Progressing | Resources are still moving toward expected state. |
| Degraded | A resource is not meeting its health expectations. |

Synced and Healthy are separate indicators. Verify both the Application and Pods.

### 10.6 Manual Synchronization dialog

The dashboard provides a Synchronize action and options such as Prune, Dry Run, Apply Only, Force, Skip Schema Validation, Auto-Create Namespace, Apply Out of Sync Only, Respect Ignore Differences, Server-Side Apply and Prune Last. Normal synchronization is generally appropriate for this project. Avoid advanced options unless required.

The observed dashboard displayed foreground as the prune propagation policy and `PRUNE: true`, consistent with the Application policy.

## 11. End-to-End CI/CD Deployment Procedure

### 11.1 Make a source change and push

```powershell
git status
git add .
git commit -m "Change for test purpose"
git push origin main
```

The recent test change was made in `Order-service/app.js`. The project branch is `main`.

### 11.2 Verify GitHub Actions

1. Open GitHub → Actions.
2. Select Build and Push Microservices Images.
3. Open the run for the source commit.
4. Verify secret validation and Docker login.
5. Verify both image builds and pushes.
6. Verify the Helm tag update step.
7. Verify the bot commit and push step.

### 11.3 Fetch bot commit

```powershell
git fetch origin
git log --oneline -5 origin/main
git pull --ff-only origin main
```

### 11.4 Verify Helm tags

```powershell
Get-Content .\helm\microservices\values.yaml
Select-String -Path .\helm\microservices\values.yaml -Pattern 'repository:|tag:'
```

Both tags should contain the full SHA used by the workflow.

### 11.5 Verify Argo CD

```powershell
kubectl get application microservices-demo -n argocd
kubectl describe application microservices-demo -n argocd
```

Confirm the repository, branch, Helm path, destination, sync status and health status.

### 11.6 Verify Kubernetes

```powershell
kubectl get deployments -n default
kubectl get pods -n default
kubectl get services -n default

kubectl get deployments -n default -o custom-columns="NAME:.metadata.name,READY:.status.readyReplicas,IMAGE:.spec.template.spec.containers[0].image"
```

Expected image references:

- `rushi1209/user_service:<full-commit-sha>`
- `rushi1209/order-service:<full-commit-sha>`

The configured replica count is two per service. Verify actual ready replicas in Kubernetes.

## 12. Verification and Observed Project Results

### 12.1 Successful Git push

The recent Order Service test commit was `ecaddcf`, with commit message `Change for test purpose`. The push to main succeeded:

```text
fb3c9f1..ecaddcf  main -> main
```

### 12.2 Argo CD dashboard observation

The supplied dashboard screenshot showed the Application as Healthy and Synced, with auto sync enabled. It displayed revision `main (cf51d85)` and a bot commit comment beginning `Update Helm image tags to ecaddcf`. The bot commit revision differs from the source commit SHA used as the image tag.

### 12.3 Previously verified Deployment output

A previous verification showed:

```text
NAME            READY   IMAGE
order-service   2       rushi1209/order-service:9b459226e7ae51901d2f0a37972c3466c5b82938
user-service    2       rushi1209/user_service:9b459226e7ae51901d2f0a37972c3466c5b82938
```

This is evidence of an earlier successful deployment, not proof that the later `ecaddcf` image is currently running. Re-run the deployment image command after the latest workflow run.

### 12.4 Evidence to capture

- Git commit and successful push.
- Successful GitHub Actions run.
- Docker Hub tags for both services.
- Updated Helm values file.
- Argo CD Application details.
- Argo CD Synced and Healthy status.
- Deployment image and ready replica output.
- Running and Ready Pods.

## 13. Troubleshooting

### 13.1 Workflow does not start

Verify the push targets `main` and the changed path matches `User-service/**`, `Order-service/**` or the workflow YAML. Changes only to Helm, k8s or argocd paths do not match the current push filter. Use `workflow_dispatch` for a manual run.

### 13.2 Docker Hub authentication failure

Check the two repository secrets and token permissions. Never print secret values.

### 13.3 Image push failure

Check repository spelling, ownership and token write permission. `user_service` uses an underscore; `order-service` uses a hyphen.

### 13.4 Helm tag update failure

The workflow expects exactly two tag lines at four spaces of indentation.

```powershell
Get-Content .\helm\microservices\values.yaml
```

### 13.5 Bot push failure

Check `contents: write`, repository Actions permissions and branch protection rules.

### 13.6 Argo CD cannot load chart

```powershell
kubectl describe application microservices-demo -n argocd
```

Confirm repository URL, branch, `helm/microservices` path and chart files. Run `helm lint` and `helm template`.

### 13.7 ImagePullBackOff

```powershell
kubectl describe pod <pod-name> -n default
kubectl logs <pod-name> -n default
```

Check image repository, tag, Docker Hub visibility and pull credentials.

### 13.8 Helm executable blocked

Use Helm through Docker rather than bypassing Windows Application Control:

```powershell
docker run --rm -v "${PWD}:/apps" -w /apps alpine/helm:latest lint helm/microservices
docker run --rm -v "${PWD}:/apps" -w /apps alpine/helm:latest template microservices helm/microservices
```

### 13.9 Argo CD dashboard unavailable

```powershell
kubectl port-forward svc/argocd-server -n argocd 8080:443
```

Keep the command running and open `https://localhost:8080`.

## 14. Security Considerations

- Store Docker Hub credentials only in GitHub Actions secrets.
- Never commit tokens, passwords or Kubernetes Secret values.
- Use least-privilege access tokens.
- Revoke and replace exposed credentials.
- Keep private repository credentials in the Argo CD namespace or an approved secret manager.
- Change the initial Argo CD admin password.
- Do not include credentials in screenshots.
- Review prune effects before removing Helm templates.
- Use commit-SHA image tags for traceability.

## 15. Useful PowerShell Command Reference

```powershell
# Git
git status
git branch --show-current
git log --oneline -5
git add .
git commit -m "Update microservice"
git push origin main
git fetch origin
git pull --ff-only origin main

# Helm values
Get-Content .\helm\microservices\values.yaml
Select-String -Path .\helm\microservices\values.yaml -Pattern 'repository:|tag:'

# Helm through Docker
docker run --rm -v "${PWD}:/apps" -w /apps alpine/helm:latest lint helm/microservices
docker run --rm -v "${PWD}:/apps" -w /apps alpine/helm:latest template microservices helm/microservices

# Kubernetes
minikube status
kubectl get nodes
kubectl get deployments -n default
kubectl get pods -n default
kubectl get services -n default
kubectl get deployments -n default -o custom-columns="NAME:.metadata.name,READY:.status.readyReplicas,IMAGE:.spec.template.spec.containers[0].image"

# Argo CD
kubectl get pods -n argocd
kubectl get services -n argocd
kubectl get application microservices-demo -n argocd
kubectl describe application microservices-demo -n argocd
kubectl port-forward svc/argocd-server -n argocd 8080:443
```

## 16. Expected Outcomes

1. Source changes are pushed to `main`.
2. GitHub Actions runs for a qualifying push or manual dispatch.
3. Docker Hub secrets are validated.
4. Both images are built and pushed with `latest` and SHA tags.
5. Helm values are updated with both SHA tags.
6. The bot commits the values update to `main`.
7. Argo CD monitors `main` at `helm/microservices`.
8. Argo CD renders and synchronizes the chart.
9. Kubernetes Deployments use the image tags declared in Helm values.
10. Both microservices' Pods become Running and Ready.
11. The Argo CD Application reports Synced and Healthy.

Verify each outcome using GitHub Actions, Docker Hub, Git, Argo CD and Kubernetes.

## 17. Conclusion

This POC extends the microservices deployment established in POC 01 by introducing automated CI and GitOps-based continuous delivery. GitHub Actions builds and publishes both microservice images, updates the Helm values with the full commit SHA and pushes the change to GitHub. Argo CD monitors the Helm chart at `helm/microservices`, renders the desired Kubernetes resources and synchronizes the Minikube cluster. Kubernetes rolls out the declared image versions and maintains the configured replicas.

Git remains the source of truth for deployment configuration.

**End of POC 02.**

---

**Manifest accuracy note:** The GitHub Actions workflow, Argo CD Application settings, image repositories, ports, replica counts, Service types and Helm values structure above are based on the project details available in this conversation. The Helm template snippets are reference implementations showing the required value bindings and resource configuration; the exact contents of the repository's `templates/*.yaml`, `_helpers.tpl` and `Chart.yaml` were not available for direct inspection while preparing this document. Preserve the committed versions of those files if their names, helpers, labels or metadata differ.
