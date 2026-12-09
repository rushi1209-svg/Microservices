# POC 03: Multi-Environment Deployment and Image Promotion Using Helm and Argo CD

**Continuation of POC 02: CI/CD Automation and GitOps Deployment Using GitHub Actions, Helm and Argo CD**

**Project:** Microservices  
**GitHub repository:** https://github.com/rushi1209-svg/Microservices.git  
**Branch:** `main`  
**Local project directory:** `C:\Users\emplo\OneDrive\Desktop\Microservices`  
**Platform:** Windows PowerShell, Docker Desktop, Minikube  
**Services:** User Service and Order Service  
**Completion date:** 09 December 2026

---

## 1. Purpose and scope

POC 02 established a CI/CD workflow that builds and pushes the User Service and Order Service images, uses a Git commit SHA as an image tag, stores Kubernetes deployment configuration in a Helm chart, and lets Argo CD reconcile the chart into Minikube.

POC 03 continues that implementation by extending deployment from one Argo CD Application in the `default` namespace to three separately managed environments:

- DEV: namespace `dev`, one replica of each service, automated synchronization.
- STAGE: namespace `stage`, two replicas of each service, manual synchronization.
- PROD: namespace `prod`, three replicas of each service, manual synchronization.

The same two container images are promoted through all three environments. The image tag used during this completed exercise was:

`c5d6b924bc8d5dc1d9f3eb989890bc2a1feaf702`

The image is not rebuilt separately for STAGE or PROD. Only the environment-specific Helm values and Argo CD Application configuration change.

### 1.1 Objectives

1. Retain the existing Helm chart and templates from POC 02.
2. Introduce environment-specific Helm values files.
3. Create a separate Argo CD Application for DEV, STAGE and PROD.
4. Configure DEV for automatic sync and STAGE/PROD for manual approval.
5. Promote the exact SHA-tagged images already deployed in DEV.
6. Verify Kubernetes Deployments, Pods, Services and EndpointSlices in each namespace.
7. Verify Argo CD reports `Synced` and `Healthy`.
8. Preserve the original `microservices-demo` Application in the `default` namespace.

## 2. Architecture and promotion model

```text
                         GitHub repository (main)
                                   |
                    +--------------+--------------+
                    |                             |
             Helm chart/templates          Environment values
                    |                    dev / stage / prod
                    |                             |
                    +--------------+--------------+
                                   |
                              Argo CD
                    +--------------+--------------+
                    |              |              |
                 DEV App        STAGE App       PROD App
                 auto sync      manual sync     manual sync
                    |              |              |
                namespace       namespace       namespace
                   dev            stage           prod
                    |              |              |
              1 User pod       2 User pods     3 User pods
              1 Order pod      2 Order pods    3 Order pods

       All environments use the same image repositories and SHA tag.
```

### 2.1 Image references promoted

| Service | Docker Hub repository | Promoted image tag |
|---|---|---|
| User Service | `rushi1209/user_service` | `c5d6b924bc8d5dc1d9f3eb989890bc2a1feaf702` |
| Order Service | `rushi1209/order-service` | `c5d6b924bc8d5dc1d9f3eb989890bc2a1feaf702` |

A Git SHA tag identifies the source revision used for the image build. In this project, the same full SHA was configured in all three environment values files.

### 2.2 Environment matrix

| Setting | DEV | STAGE | PROD |
|---|---:|---:|---:|
| Kubernetes namespace | `dev` | `stage` | `prod` |
| User Service replicas | 1 | 2 | 3 |
| Order Service replicas | 1 | 2 | 3 |
| User image | Same SHA | Same SHA | Same SHA |
| Order image | Same SHA | Same SHA | Same SHA |
| Argo CD sync | Automated | Manual | Manual |
| Argo CD Application | `microservices-dev` | `microservices-stage` | `microservices-prod` |
| Helm values file | `values-dev.yaml` | `values-stage.yaml` | `values-prod.yaml` |

---

## 3. Prerequisites and working directory

The exercise continued from the existing POC 02 repository and Minikube cluster. The current Kubernetes context was verified as `minikube`.

```powershell
Set-Location C:\Users\emplo\OneDrive\Desktop\Microservices

kubectl config current-context
kubectl get nodes
git branch --show-current
git status
```

Expected current context:

```text
minikube
```

The local Helm executable was blocked by Windows Application Control in the earlier work. Helm commands were therefore run using the Helm container image through Docker. This POC continues that approach.

Example Helm command pattern:

```powershell
docker run --rm -v "${PWD}:/workspace" -w /workspace alpine/helm:3.17.3 lint ./helm/microservices
```

Render a particular environment using its values file:

```powershell
docker run --rm -v "${PWD}:/workspace" -w /workspace alpine/helm:3.17.3 template microservices ./helm/microservices -n dev -f ./helm/microservices/values-dev.yaml
```

Change the namespace and values file for STAGE or PROD when rendering those environments.

---

## 4. Helm chart and environment values

### 4.1 Shared chart structure

The shared chart remains in `helm/microservices`. It contains the templates for both Deployments and both Services. Environment-specific files provide the replica counts and image references.

```text
Microservices/
├── .github/
│   └── workflows/
│       └── docker-build-push.yaml
├── argocd/
│   ├── microservices-dev.yaml
│   ├── microservices-stage.yaml
│   └── microservices-prod.yaml
├── helm/
│   └── microservices/
│       ├── Chart.yaml
│       ├── values.yaml
│       ├── values-dev.yaml
│       ├── values-stage.yaml
│       ├── values-prod.yaml
│       └── templates/
│           ├── _helpers.tpl
│           ├── user-deployment.yaml
│           ├── user-service.yaml
│           ├── order-deployment.yaml
│           └── order-service.yaml
├── User-service/
└── Order-service/
```

The templates use Helm values such as `.Values.userService.replicaCount`, `.Values.userService.image.repository`, `.Values.userService.image.tag`, and the equivalent `orderService` properties. The chart is reused; there is no separate chart copy for each environment.

### 4.2 Common chart defaults

`values.yaml` remains the chart's default values file. Environment-specific values files override the relevant settings when Argo CD renders the chart. The environment files are explicitly selected in each Application manifest.

### 4.3 DEV values file

Path: `helm/microservices/values-dev.yaml`

The effective DEV configuration used in this deployment was:

```yaml
userService:
  replicaCount: 1
  image:
    repository: rushi1209/user_service
    tag: "c5d6b924bc8d5dc1d9f3eb989890bc2a1feaf702"
    pullPolicy: IfNotPresent

orderService:
  replicaCount: 1
  image:
    repository: rushi1209/order-service
    tag: "c5d6b924bc8d5dc1d9f3eb989890bc2a1feaf702"
    pullPolicy: IfNotPresent
```

### 4.4 STAGE values file

Path: `helm/microservices/values-stage.yaml`

The final corrected STAGE configuration was:

```yaml
userService:
  replicaCount: 2
  image:
    repository: rushi1209/user_service
    tag: "c5d6b924bc8d5dc1d9f3eb989890bc2a1feaf702"
    pullPolicy: IfNotPresent

orderService:
  replicaCount: 2
  image:
    repository: rushi1209/order-service
    tag: "c5d6b924bc8d5dc1d9f3eb989890bc2a1feaf702"
    pullPolicy: IfNotPresent
```

### 4.5 PROD values file

Path: `helm/microservices/values-prod.yaml`

The final PROD configuration was:

```yaml
userService:
  replicaCount: 3
  image:
    repository: rushi1209/user_service
    tag: "c5d6b924bc8d5dc1d9f3eb989890bc2a1feaf702"
    pullPolicy: IfNotPresent

orderService:
  replicaCount: 3
  image:
    repository: rushi1209/order-service
    tag: "c5d6b924bc8d5dc1d9f3eb989890bc2a1feaf702"
    pullPolicy: IfNotPresent
```

### 4.6 Why the values files are separate

The chart templates describe how to create the Kubernetes objects. The values files describe how each environment should configure those objects.

For example, the Deployment template can remain identical while the `replicaCount` changes from 1 to 2 to 3. The image repository and tag remain identical across environments during this promotion.

`IfNotPresent` allows a node to use an image already present locally. Because the tags are immutable-by-convention SHA tags in this workflow, each new source revision receives a different tag. For stronger supply-chain immutability, record and deploy registry digests as a separate enhancement.

### 4.7 Validate Helm rendering

Run lint:

```powershell
docker run --rm -v "${PWD}:/workspace" -w /workspace alpine/helm:3.17.3 lint ./helm/microservices
```

Render DEV:

```powershell
docker run --rm -v "${PWD}:/workspace" -w /workspace alpine/helm:3.17.3 template microservices ./helm/microservices -n dev -f ./helm/microservices/values-dev.yaml
```

Render STAGE:

```powershell
docker run --rm -v "${PWD}:/workspace" -w /workspace alpine/helm:3.17.3 template microservices ./helm/microservices -n stage -f ./helm/microservices/values-stage.yaml
```

Render PROD:

```powershell
docker run --rm -v "${PWD}:/workspace" -w /workspace alpine/helm:3.17.3 template microservices ./helm/microservices -n prod -f ./helm/microservices/values-prod.yaml
```

Rendering verifies the desired YAML output; it does not deploy resources.

---

## 5. DEV Argo CD Application

### 5.1 Application manifest

Path: `argocd/microservices-dev.yaml`

```yaml
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
  name: microservices-dev
  namespace: argocd
spec:
  project: default
  source:
    repoURL: https://github.com/rushi1209-svg/Microservices.git
    targetRevision: main
    path: helm/microservices
    helm:
      valueFiles:
        - values-dev.yaml
  destination:
    server: https://kubernetes.default.svc
    namespace: dev
  syncPolicy:
    automated:
      prune: true
      selfHeal: true
    syncOptions:
      - CreateNamespace=true
```

### 5.2 Explanation

- `metadata.name`: identifies the Argo CD Application as `microservices-dev`.
- `metadata.namespace`: stores the Application custom resource in `argocd`.
- `source.repoURL`: Git repository containing the chart.
- `targetRevision`: branch Argo CD monitors, `main`.
- `path`: shared Helm chart directory.
- `helm.valueFiles`: selects `values-dev.yaml`.
- `destination.namespace`: deploys chart resources into `dev`.
- `automated`: enables automatic reconciliation for DEV.
- `prune`: permits removal of managed resources removed from desired Git configuration.
- `selfHeal`: corrects supported live drift.
- `CreateNamespace=true`: allows Argo CD to create the destination namespace if it does not exist.

### 5.3 Commit and push DEV Application manifest

The manifest was added to Git and pushed successfully:

```powershell
git add .\argocd\microservices-dev.yaml
git commit -m "Add Argo CD DEV application"
git push origin main
```

Observed commit:

```text
45ef441 Add Argo CD DEV application
```

### 5.4 Apply the Application

```powershell
kubectl apply -f .\argocd\microservices-dev.yaml
```

Check the Application:

```powershell
kubectl get applications -n argocd
kubectl get application microservices-dev -n argocd
```

### 5.5 Verify DEV resources

```powershell
kubectl get deployments -n dev -o wide
kubectl get pods -n dev
kubectl get services -n dev
kubectl get application microservices-dev -n argocd
kubectl get endpoints -n dev
```

Observed Deployment output:

```text
NAME            READY   UP-TO-DATE   AVAILABLE   CONTAINERS      IMAGES
order-service   1/1     1            1           order-service   rushi1209/order-service:c5d6b924bc8d5dc1d9f3eb989890bc2a1feaf702
user-service    1/1     1            1           user-service    rushi1209/user_service:c5d6b924bc8d5dc1d9f3eb989890bc2a1feaf702
```

Observed Pods:

```text
NAME                             READY   STATUS    RESTARTS
order-service-65f495b6b6-vrjc8   1/1     Running   0
user-service-7d98c6fb48-lwkrd    1/1     Running   0
```

Observed Services:

```text
NAME            TYPE        PORT(S)
order-service   NodePort    80:32013/TCP
user-service    ClusterIP   80/TCP
```

Observed Argo CD status:

```text
NAME                SYNC STATUS   HEALTH STATUS
microservices-dev   Synced        Healthy
```

Observed service endpoints:

```text
NAME            ENDPOINTS
order-service   10.244.0.19:3001
user-service    10.244.0.20:3000
```

The command returned a Kubernetes warning that the legacy `v1 Endpoints` API is deprecated in Kubernetes v1.33+. The endpoint data was present. Use EndpointSlices for current checks:

```powershell
kubectl get endpointslices -n dev
```

---

## 6. STAGE Argo CD Application

### 6.1 Update and verify STAGE values

The first STAGE values file still contained the placeholder tag `abc1234`. It was corrected to the exact SHA used in DEV.

Open the file:

```powershell
notepad .\helm\microservices\values-stage.yaml
```

Save the final YAML shown in Section 4.4, then verify:

```powershell
Get-Content .\helm\microservices\values-stage.yaml
```

Both image tags must be the same full SHA. Do not synchronize STAGE while a placeholder tag remains.

### 6.2 Create STAGE Application manifest

The first attempt to apply the file returned:

```text
error: the path ".\\argocd\\microservices-stage.yaml" does not exist
```

This meant the manifest file had not yet been created or saved at that path. The file was then created using Notepad.

```powershell
notepad .\argocd\microservices-stage.yaml
```

Final manifest:

```yaml
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
  name: microservices-stage
  namespace: argocd
spec:
  project: default
  source:
    repoURL: https://github.com/rushi1209-svg/Microservices.git
    targetRevision: main
    path: helm/microservices
    helm:
      valueFiles:
        - values-stage.yaml
  destination:
    server: https://kubernetes.default.svc
    namespace: stage
  syncPolicy:
    syncOptions:
      - CreateNamespace=true
```

There is no `automated` block. Therefore, changes are not automatically synchronized into STAGE; a person must approve the sync action in the Argo CD dashboard.

Verify the file and apply it:

```powershell
Get-ChildItem .\argocd\microservices-stage.yaml
kubectl apply -f .\argocd\microservices-stage.yaml
```

### 6.3 Commit and push STAGE configuration

The values and Application manifest were committed and pushed:

```powershell
git add .\helm\microservices\values-stage.yaml
git add .\argocd\microservices-stage.yaml
git commit -m "Promote verified images to STAGE"
git push origin main
```

Observed commit:

```text
76649d5 Promote verified images to STAGE
```

Repository verification:

```powershell
git status
git log -1 --oneline
Get-Content .\helm\microservices\values-stage.yaml
```

Observed Git state:

```text
On branch main
Your branch is up to date with 'origin/main'
nothing to commit, working tree clean
76649d5 Promote verified images to STAGE
```

### 6.4 Refresh and inspect STAGE

The Application initially showed `Unknown` sync status and `Healthy` health status. Its detailed description later showed the desired Services and Deployments as `OutOfSync`, and health as `Missing`. This indicated the desired resources had not yet been created in the destination namespace.

Refresh the comparison after pushing the corrected Git configuration:

```powershell
kubectl annotate application microservices-stage -n argocd argocd.argoproj.io/refresh=hard --overwrite
kubectl get application microservices-stage -n argocd
kubectl describe application microservices-stage -n argocd
```

The refresh annotation requests a hard refresh of the Application's comparison state. It does not itself deploy resources.

### 6.5 Manually synchronize STAGE

In the Argo CD dashboard:

1. Open `microservices-stage`.
2. Confirm the source repository, `main` revision, chart path `helm/microservices`, and Helm values file `values-stage.yaml`.
3. Click **SYNC**.
4. Review the resources Argo CD proposes to create.
5. Click **SYNCHRONIZE** to approve.

The Application was subsequently reported as `Synced` and `Healthy`.

### 6.6 Verify STAGE resources

```powershell
kubectl get deployments -n stage -o wide
kubectl get pods -n stage
kubectl get services -n stage
kubectl get endpointslices -n stage
kubectl get application microservices-stage -n argocd
```

Observed Deployments:

```text
NAME            READY   UP-TO-DATE   AVAILABLE   IMAGES
order-service   2/2     2            2           rushi1209/order-service:c5d6b924bc8d5dc1d9f3eb989890bc2a1feaf702
user-service    2/2     2            2           rushi1209/user_service:c5d6b924bc8d5dc1d9f3eb989890bc2a1feaf702
```

Observed Pods:

```text
NAME                             READY   STATUS    RESTARTS
order-service-65f495b6b6-89ws7   1/1     Running   0
order-service-65f495b6b6-cm87x   1/1     Running   0
user-service-7d98c6fb48-bwv2m    1/1     Running   0
user-service-7d98c6fb48-krl79    1/1     Running   0
```

Observed Services:

```text
NAME            TYPE        PORT(S)
order-service   NodePort    80:32474/TCP
user-service    ClusterIP   80/TCP
```

The Argo CD dashboard screenshot showed all four STAGE resources—two Services and two Deployments—as `Healthy` and `Synced`.

---

## 7. PROD Argo CD Application

### 7.1 Update PROD values

The first PROD values screenshot showed the correct replica counts of three, but both image tags still contained `abc1234`. Those placeholders were replaced with the verified SHA.

Open the file:

```powershell
notepad .\helm\microservices\values-prod.yaml
```

Final PROD values:

```yaml
userService:
  replicaCount: 3
  image:
    repository: rushi1209/user_service
    tag: "c5d6b924bc8d5dc1d9f3eb989890bc2a1feaf702"
    pullPolicy: IfNotPresent

orderService:
  replicaCount: 3
  image:
    repository: rushi1209/order-service
    tag: "c5d6b924bc8d5dc1d9f3eb989890bc2a1feaf702"
    pullPolicy: IfNotPresent
```

Verify:

```powershell
Get-Content .\helm\microservices\values-prod.yaml
```

### 7.2 Commit and push PROD values

```powershell
git add .\helm\microservices\values-prod.yaml
git commit -m "Promote verified images to PROD"
git push origin main
```

Observed successful push:

```text
76649d5..863623c  main -> main
```

The push output establishes that the PROD values change reached `main` at commit `863623c`.

### 7.3 Create PROD Application manifest

Create the file:

```powershell
notepad .\argocd\microservices-prod.yaml
```

Manifest:

```yaml
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
  name: microservices-prod
  namespace: argocd
spec:
  project: default
  source:
    repoURL: https://github.com/rushi1209-svg/Microservices.git
    targetRevision: main
    path: helm/microservices
    helm:
      valueFiles:
        - values-prod.yaml
  destination:
    server: https://kubernetes.default.svc
    namespace: prod
  syncPolicy:
    syncOptions:
      - CreateNamespace=true
```

Like STAGE, PROD has no `automated` block and therefore uses manual synchronization.

### 7.4 Commit, push and apply PROD Application

```powershell
git add .\argocd\microservices-prod.yaml
git commit -m "Add Argo CD PROD application"
git push origin main
```

Then register the Application with the cluster:

```powershell
kubectl apply -f .\argocd\microservices-prod.yaml
```

Check all Applications:

```powershell
kubectl get applications -n argocd
```

The reported final Application list was:

```text
NAME                  SYNC STATUS   HEALTH STATUS
microservices-demo    Synced        Healthy
microservices-dev     Synced        Healthy
microservices-prod    Synced        Healthy
microservices-stage   Synced        Healthy
```

### 7.5 Manually synchronize PROD

In the Argo CD dashboard:

1. Open `microservices-prod`.
2. Verify the chart path and `values-prod.yaml`.
3. Click **SYNC**.
4. Review the two Deployments and two Services.
5. Click **SYNCHRONIZE** to approve the production deployment.

The final Argo CD Application list reported PROD as `Synced` and `Healthy`.

### 7.6 Verify PROD resources

```powershell
kubectl get deployments -n prod -o wide
kubectl get pods -n prod
kubectl get services -n prod
kubectl get endpointslices -n prod
kubectl get application microservices-prod -n argocd
```

Observed PROD Deployments:

```text
NAME            READY   UP-TO-DATE   AVAILABLE   IMAGES
order-service   3/3     3            3           rushi1209/order-service:c5d6b924bc8d5dc1d9f3eb989890bc2a1feaf702
user-service    3/3     3            3           rushi1209/user_service:c5d6b924bc8d5dc1d9f3eb989890bc2a1feaf702
```

This confirms three ready replicas for each service and the same SHA-tagged images used in DEV and STAGE.

---

## 8. Final verification summary

### 8.1 Argo CD Applications

The final reported Application output was:

```text
NAME                  SYNC STATUS   HEALTH STATUS
microservices-demo    Synced        Healthy
microservices-dev     Synced        Healthy
microservices-prod    Synced        Healthy
microservices-stage   Synced        Healthy
```

`microservices-demo` is the original POC 02 Application in `default`. It was retained and not replaced by the new environment Applications.

### 8.2 Deployment replica summary

| Namespace | Deployment | Desired replicas | Verified ready |
|---|---|---:|---:|
| `dev` | `user-service` | 1 | 1/1 |
| `dev` | `order-service` | 1 | 1/1 |
| `stage` | `user-service` | 2 | 2/2 |
| `stage` | `order-service` | 2 | 2/2 |
| `prod` | `user-service` | 3 | 3/3 |
| `prod` | `order-service` | 3 | 3/3 |

Total expected and verified application Pods from the reported Deployment/Pod output: 12.

### 8.3 Same-image promotion check

| Environment | User Service image | Order Service image |
|---|---|---|
| DEV | `rushi1209/user_service:c5d6b924bc8d5dc1d9f3eb989890bc2a1feaf702` | `rushi1209/order-service:c5d6b924bc8d5dc1d9f3eb989890bc2a1feaf702` |
| STAGE | Same SHA | Same SHA |
| PROD | Same SHA | Same SHA |

This is the central promotion result: environment replica counts differ, but image references remain the same.

### 8.4 Useful final commands

Run all environment checks:

```powershell
kubectl get applications -n argocd

kubectl get deployments -n dev -o wide
kubectl get pods -n dev
kubectl get services -n dev
kubectl get endpointslices -n dev

kubectl get deployments -n stage -o wide
kubectl get pods -n stage
kubectl get services -n stage
kubectl get endpointslices -n stage

kubectl get deployments -n prod -o wide
kubectl get pods -n prod
kubectl get services -n prod
kubectl get endpointslices -n prod
```

A compact deployment/image report can be generated with:

```powershell
kubectl get deployments -n dev -o custom-columns="NAMESPACE:.metadata.namespace,NAME:.metadata.name,READY:.status.readyReplicas,IMAGE:.spec.template.spec.containers[0].image"
kubectl get deployments -n stage -o custom-columns="NAMESPACE:.metadata.namespace,NAME:.metadata.name,READY:.status.readyReplicas,IMAGE:.spec.template.spec.containers[0].image"
kubectl get deployments -n prod -o custom-columns="NAMESPACE:.metadata.namespace,NAME:.metadata.name,READY:.status.readyReplicas,IMAGE:.spec.template.spec.containers[0].image"
```

---

## 9. Troubleshooting encountered during the exercise

### 9.1 STAGE manifest path did not exist

Error:

```text
error: the path ".\\argocd\\microservices-stage.yaml" does not exist
```

Cause: the file had not been created/saved at the specified location.

Resolution:

```powershell
Get-ChildItem .\argocd
notepad .\argocd\microservices-stage.yaml
Get-ChildItem .\argocd\microservices-stage.yaml
kubectl apply -f .\argocd\microservices-stage.yaml
```

### 9.2 STAGE initially showed `Unknown`, then `OutOfSync` and `Missing`

The Application description later showed the desired Services and Deployments as missing from the `stage` namespace. The values file also still contained `abc1234` at first.

Resolution:

1. Replace both placeholder tags with the verified full SHA.
2. Commit and push the values file and Application manifest.
3. Request an Argo CD hard refresh.
4. Inspect the Application comparison.
5. Manually synchronize through the dashboard.
6. Verify the Deployments, Pods, Services and Application status.

Refresh command:

```powershell
kubectl annotate application microservices-stage -n argocd argocd.argoproj.io/refresh=hard --overwrite
```

The refresh is not a substitute for sync; it only asks Argo CD to refresh its comparison.

### 9.3 PROD had placeholder image tags

The initial PROD values screenshot showed `abc1234`. The replica counts were already three. The image tags were updated to the same full SHA used in DEV and STAGE before the PROD Application was synchronized.

### 9.4 Helm CLI blocked by Windows Application Control

Use the Docker-based Helm invocation:

```powershell
docker run --rm -v "${PWD}:/workspace" -w /workspace alpine/helm:3.17.3 lint ./helm/microservices
```

Do not attempt to bypass the device's Application Control policy.

### 9.5 Check detailed Argo CD Application state

```powershell
kubectl describe application microservices-dev -n argocd
kubectl describe application microservices-stage -n argocd
kubectl describe application microservices-prod -n argocd
```

Review `Conditions`, `Source`, `Sync`, `Health`, `Resources` and `Events`.

### 9.6 Check Pod events and logs

If a Pod is not Ready:

```powershell
kubectl describe pod <pod-name> -n <namespace>
kubectl logs <pod-name> -n <namespace>
kubectl get events -n <namespace> --sort-by=.lastTimestamp
```

Replace `<pod-name>` and `<namespace>` with the actual values. For example, use `stage` or `prod` as appropriate.

---

## 10. Git commit history recorded during POC 03

The following commits were explicitly observed during this exercise:

| Commit | Message | Purpose |
|---|---|---|
| `45ef441` | `Add Argo CD DEV application` | Add DEV Application manifest |
| `76649d5` | `Promote verified images to STAGE` | Commit corrected STAGE values and STAGE Application |
| `863623c` | PROD values push | Successful push after updating PROD values |

The PROD Application manifest was also committed and pushed before applying it, but its exact commit hash was not captured in the command output included in this record. Do not infer that hash.

The final repository was used with branch `main`. To inspect the exact current history:

```powershell
git status
git log --oneline -10
```

---

## 11. Evidence and screenshots to include

Capture the following evidence from the actual environment:

1. GitHub repository tree showing `argocd/microservices-dev.yaml`, `microservices-stage.yaml`, `microservices-prod.yaml`.
2. Helm folder showing `values-dev.yaml`, `values-stage.yaml`, and `values-prod.yaml`.
3. Each values file showing replica counts and the common SHA tag.
4. Argo CD Applications list showing DEV, STAGE and PROD as `Synced` and `Healthy`.
5. Argo CD STAGE resource tree showing two Services and two Deployments as `Healthy` and `Synced`.
6. DEV deployment command output showing `1/1` replicas for both services.
7. STAGE deployment command output showing `2/2` replicas for both services.
8. PROD deployment command output showing `3/3` replicas for both services.
9. Pod output showing the expected number of Running and Ready Pods.
10. Service and EndpointSlice output for each namespace.

Do not include passwords, tokens or other credentials in screenshots.

---

## 12. Conclusion

POC 03 extends the POC 02 microservices CI/CD and GitOps implementation into a three-environment deployment model. A single Helm chart is reused by three Argo CD Applications. Each Application selects its own values file and deploys into its own Kubernetes namespace.

DEV uses one replica per service and automatic synchronization. STAGE uses two replicas per service and manual synchronization. PROD uses three replicas per service and manual synchronization. The same User Service and Order Service image SHA was promoted through all environments without rebuilding the images.

The reported final results confirmed that all three environment Applications were `Synced` and `Healthy`, and the Kubernetes Deployments were ready at 1/1 in DEV, 2/2 in STAGE and 3/3 in PROD. The original `microservices-demo` Application in `default` remained present and healthy.

This completes the demonstrated DEV → STAGE → PROD Helm and Argo CD promotion workflow on Minikube.
