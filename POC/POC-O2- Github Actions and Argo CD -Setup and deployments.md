# POC 02: CI/CD Automation Using GitHub Actions and Argo CD

------------------------------------------------------------------------

## 1. Project Overview

### 1.1 Introduction

This Proof of Concept (POC) demonstrates a CI/CD workflow for the existing microservices application using **GitHub Actions** for Continuous Integration (CI) and **Argo CD** for Continuous Delivery (CD) using the GitOps approach.

The application contains two independent microservices:

- **User Service** — built from `User-service/` and published as `rushi1209/user_service`.
- **Order Service** — built from `Order-service/` and published as `rushi1209/order-service`.

Kubernetes manifests are stored in the `k8s/` directory. Argo CD monitors this directory in the GitHub repository and reconciles the Kubernetes cluster with the desired state declared in Git.

### 1.2 Objectives

- Configure a GitHub Actions workflow.
- Build Docker images for both microservices.
- Push `latest` and Git commit SHA image tags to Docker Hub.
- Install Argo CD in the Minikube Kubernetes cluster.
- Configure Argo CD to access the GitHub repository.
- Create an Argo CD Application that monitors the `k8s/` directory.
- Enable automated synchronization, pruning and self-healing.
- Verify the deployed Kubernetes resources in the Argo CD dashboard.

### 1.3 Tools and Technologies

  Tool            Purpose                                       
  --------------  ----------------------------------------------
  GitHub          Source code and Kubernetes manifest repository
  GitHub Actions  CI workflow automation                        
  Docker          Build container images                        
  Docker Hub      Store and distribute container images         
  Kubernetes      Container orchestration                       
  Minikube        Local Kubernetes cluster                      
  kubectl         Kubernetes command-line interface             
  Argo CD         GitOps-based continuous delivery              
  PowerShell      Run commands on Windows                       

------------------------------------------------------------------------

## 2. Project Repository Structure

![Project folder structure showing GitHub Actions workflow, Argo CD files, Kubernetes manifests and microservice folders](POC_02_GitHub_Actions_ArgoCD_assets/05-project-folder-structure.png)

The screenshots show the following important repository structure:

``` text
Microservices/
├── .github/
│   └── workflows/
│       └── docker-build-push.yaml
├── argocd/
│   ├── .gitignore
│   ├── application.yaml
│   ├── github-repo-secret.yaml
│   └── update-repo.json
├── k8s/
│   ├── order-deployment.yaml
│   ├── order-service.yaml
│   ├── user-deployment.yaml
│   └── user-service.yaml
├── Order-service/
│   ├── app.js
│   ├── Dockerfile
│   └── package.json
├── User-service/
│   ├── app.js
│   ├── Dockerfile
│   └── package.json
└── POC/
```

The screenshots identify the GitHub repository as:

`https://github.com/rushi1209-svg/Microservices.git`

The workflow file is located at `.github/workflows/docker-build-push.yaml`. The Argo CD Application points to the `k8s` directory, not to the repository root.

------------------------------------------------------------------------

## 3. CI/CD Architecture and Workflow

### 3.1 High-Level Flow

``` text
Developer
   |
   | Push changes to main
   v
GitHub Repository
   |
   | GitHub Actions workflow trigger
   v
GitHub Actions (CI)
   |
   +--> Checkout source code
   |
   +--> Set up Docker Buildx
   |
   +--> Authenticate to Docker Hub
   |
   +--> Build User Service image
   |       |
   |       +--> Push latest and commit-SHA tags
   |
   +--> Build Order Service image
           |
           +--> Push latest and commit-SHA tags

Kubernetes manifest changes committed to Git
   |
   v
Argo CD (CD / GitOps)
   |
   +--> Monitors repository branch main
   |
   +--> Reads manifests from k8s/
   |
   +--> Compares Git desired state with cluster state
   |
   +--> Automated Sync / Prune / Self-Heal
   |
   v
Minikube Kubernetes Cluster
   |
   +--> User Deployment and Service
   |
   +--> Order Deployment and Service
```

### 3.2 CI and CD Responsibilities

**GitHub Actions (CI and GitOps hand-off):**

- Runs when qualifying changes are pushed to `main`, or when manually started.
- Builds the User Service and Order Service Docker images.
- Authenticates to Docker Hub using GitHub Actions secrets.
- Pushes both `latest` and commit-SHA tags.
- Rewrites the image fields in both Kubernetes Deployment manifests to use the commit-SHA tag.
- Commits and pushes the updated manifests to the `main` branch using the built-in `GITHUB_TOKEN` permission `contents: write`.

**Argo CD (CD):**

- Watches the Git repository and the `k8s/` path on branch `main`.
- Reads Kubernetes YAML manifests from Git.
- Compares the desired state in Git with the live cluster state.
- Applies changes automatically because automated sync is configured.
- Removes resources no longer declared in Git when pruning is enabled.
- Reconciles manual drift when self-healing is enabled.

**Important:** Argo CD does not monitor Docker Hub for new tags. This updated workflow bridges CI and GitOps by changing the Deployment image references in `k8s/` to the exact commit-SHA tags, then committing those manifest changes to Git. Argo CD detects the Git change and deploys the image version declared in the manifests.

------------------------------------------------------------------------

## 4. GitHub Actions Configuration

### 4.1 Workflow File

**File:** `.github/workflows/docker-build-push.yaml`

The workflow shown in the screenshots is:

``` yaml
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

      - name: Update Kubernetes Manifests
        env:
          DOCKERHUB_USERNAME: ${{ secrets.DOCKERHUB_USERNAME }}
          IMAGE_TAG: ${{ github.sha }}
        run: |
          sed -i -E "s|^([[:space:]]*image:[[:space:]]*).*user_service:.*$|\1${DOCKERHUB_USERNAME}/user_service:${IMAGE_TAG}|" k8s/user-deployment.yaml
          sed -i -E "s|^([[:space:]]*image:[[:space:]]*).*order-service:.*$|\1${DOCKERHUB_USERNAME}/order-service:${IMAGE_TAG}|" k8s/order-deployment.yaml

          echo "Updated Kubernetes image references:"
          grep "image:" k8s/user-deployment.yaml
          grep "image:" k8s/order-deployment.yaml

          grep -q "image:.*${DOCKERHUB_USERNAME}/user_service:${IMAGE_TAG}" k8s/user-deployment.yaml
          grep -q "image:.*${DOCKERHUB_USERNAME}/order-service:${IMAGE_TAG}" k8s/order-deployment.yaml

          git diff --check

      - name: Commit and Push Manifest Changes
        env:
          IMAGE_TAG: ${{ github.sha }}
        run: |
          git config user.name "github-actions[bot]"
          git config user.email "41898282+github-actions[bot]@users.noreply.github.com"

          git add k8s/user-deployment.yaml k8s/order-deployment.yaml

          if git diff --cached --quiet; then
            echo "No Kubernetes manifest changes detected."
          else
            git commit -m "Update Kubernetes image tags to ${IMAGE_TAG}"
            git push origin HEAD:main
          fi
```

### 4.2 Workflow Trigger Explanation

  Configuration                               Description                                                      
  ------------------------------------------  -----------------------------------------------------------------
  `push`                                      Starts the workflow when a qualifying push occurs.               
  `branches: main`                            Limits push-triggered runs to the `main` branch.                 
  `User-service/**`                           Triggers the workflow when files in User Service change.         
  `Order-service/**`                          Triggers the workflow when files in Order Service change.        
  `.github/workflows/docker-build-push.yaml`  Triggers the workflow when this workflow file changes.           
  `workflow_dispatch`                         Allows a user to start the workflow manually from GitHub Actions.

A push that changes only files outside the listed paths does not match this push path filter. Manual dispatch remains available.

### 4.3 Job and Steps Explanation

  Workflow instruction             Description                                         
  -------------------------------  ----------------------------------------------------
  `jobs`                           Defines the jobs executed by the workflow.          
  `build-and-push`                 Names the job that builds and publishes the images. 
  `runs-on: ubuntu-latest`         Runs the job on a GitHub-hosted Ubuntu runner.      
  `steps`                          Lists the actions and commands executed by the job. 
  `actions/checkout@v4`            Checks out the repository source code on the runner.
  `docker/setup-buildx-action@v3`  Sets up Docker Buildx for image building.           
  `docker/login-action@v3`         Authenticates the runner to Docker Hub.             
  `docker/build-push-action@v6`    Builds and pushes the specified Docker image.       

### 4.4 Configure GitHub Actions Secrets

![GitHub Actions workflow showing push triggers, path filters, manual dispatch and Docker Hub login](POC_02_GitHub_Actions_ArgoCD_assets/01-github-actions-workflow-trigger-and-login.png)

The workflow reads credentials from GitHub repository secrets. Configure these in the repository:

1. Open the GitHub repository.
2. Navigate to **Settings**.
3. Open **Secrets and variables** → **Actions**.
4. Select **New repository secret**.
5. Create the following secrets:

  Secret name           Value                                                    
  --------------------  ---------------------------------------------------------
  `DOCKERHUB_USERNAME`  Docker Hub username, shown in this project as `rushi1209`
  `DOCKERHUB_TOKEN`     Docker Hub access token                                  

Use a Docker Hub access token rather than placing a Docker Hub password in the workflow. Never write the actual token in the YAML file, screenshots, POC, or Git repository.

### 4.5 Image Names and Tags

The workflow publishes these image references:

  Microservice   `latest` tag                      Commit-SHA tag                         
  -------------  --------------------------------  ---------------------------------------
  User Service   `rushi1209/user_service:latest`   `rushi1209/user_service:${github.sha}` 
  Order Service  `rushi1209/order-service:latest`  `rushi1209/order-service:${github.sha}`

`${{ github.sha }}` is a GitHub Actions expression that resolves to the commit SHA for the workflow run. It provides an immutable version identifier for the image produced by that run.

### 4.6 Workflow Execution and Verification

![GitHub Actions workflow steps building and pushing User Service and Order Service images](POC_02_GitHub_Actions_ArgoCD_assets/02-github-actions-build-and-push-services.png)

1. Commit and push a change under `User-service/`, `Order-service/`, or the workflow file to `main`.
2. Open the GitHub repository.
3. Select the **Actions** tab.
4. Open the **Build and Push Microservices Images** workflow run.
5. Review the job steps.
6. Confirm that both image build-and-push steps complete successfully.
7. Verify the image tags in the corresponding Docker Hub repositories.

The screenshots show the workflow definition and the build/push steps. They do not show a particular successful workflow run, so success must be confirmed in the Actions run history.


### 4.7 Update Kubernetes Deployment Manifests

After both image builds and pushes succeed, the workflow updates the image fields in:

- `k8s/user-deployment.yaml`
- `k8s/order-deployment.yaml`

The updated image references use `${{ github.sha }}` rather than the mutable `latest` tag. For example:

```yaml
image: rushi1209/user_service:<full-commit-sha>
image: rushi1209/order-service:<full-commit-sha>
```

The actual SHA is supplied by GitHub Actions at runtime. The `sed -E` expressions retain the existing leading whitespace before `image:`. Preserving indentation is essential because YAML uses indentation to represent nesting.

The workflow then prints the image lines, checks that both expected image references were updated, and runs `git diff --check` to detect whitespace errors. If either expected image line is missing, the workflow step fails rather than silently committing unchanged manifests.

### 4.8 Commit and Push the Manifest Changes

The workflow configures a Git identity for `github-actions[bot]`, stages only the two Deployment manifests, and checks whether there are staged changes.

If there are changes, it creates a commit such as:

```text
Update Kubernetes image tags to <full-commit-sha>
```

It then pushes the commit to `main` using:

```bash
git push origin HEAD:main
```

The workflow declares:

```yaml
permissions:
  contents: write
```

This grants the workflow's built-in `GITHUB_TOKEN` permission to write repository contents. In GitHub, verify **Settings → Actions → General → Workflow permissions** and ensure the workflow is allowed to have read and write permissions. Repository or organization policy and branch protection rules can still restrict pushes; if direct pushes to `main` are blocked, use a pull-request-based manifest update instead.

### 4.9 Why the Workflow Does Not Run in an Infinite Loop

The push trigger includes only:

- `User-service/**`
- `Order-service/**`
- `.github/workflows/docker-build-push.yaml`

It intentionally does not include `k8s/**`. Therefore, the bot's manifest-only commit does not match the configured path filter.

In addition, pushes made using the repository's `GITHUB_TOKEN` do not normally trigger another workflow run, except for specific events such as `workflow_dispatch` and `repository_dispatch`. The path filter is an additional safeguard against repeated builds.

A manual run started through `workflow_dispatch` is not restricted by the push path filter.

### 4.10 GitHub Actions Workflow Permissions

The `permissions` block is a top-level workflow setting, aligned with `name`, `on`, and `jobs`. It must not be indented under `jobs` or under an individual step.

| Workflow instruction | Description |
|---|---|
| `permissions` | Defines the access granted to the workflow token. |
| `contents: write` | Allows the workflow token to commit and push repository content, subject to repository policies. |
| `GITHUB_TOKEN` | Short-lived token automatically provided by GitHub Actions to the workflow. |
| `github.sha` | Full commit SHA associated with the workflow run; used as the image tag. |
| `git add` | Stages only the Kubernetes Deployment manifests for the manifest-update commit. |
| `git diff --cached --quiet` | Checks whether staged manifest changes exist before creating a commit. |


------------------------------------------------------------------------

## 5. Argo CD Installation on Minikube

### 5.1 Prerequisites

Before installing Argo CD, verify that Docker Desktop and Minikube are running.

Run in PowerShell:

``` powershell
docker version
minikube status
kubectl get nodes
```

The Minikube node should be Ready before proceeding.

### 5.2 Create the Argo CD Namespace

``` powershell
kubectl create namespace argocd
```

If the namespace already exists, Kubernetes may report that it already exists; continue with the installation.

### 5.3 Install Argo CD

Apply the official Argo CD installation manifest:

``` powershell
kubectl apply -n argocd -f https://raw.githubusercontent.com/argoproj/argo-cd/stable/manifests/install.yaml
```

This installs the Argo CD components into the `argocd` namespace. The dashboard screenshot supplied for this POC displays Argo CD version `v3.6.4`.

### 5.4 Verify Argo CD Pods and Services

``` powershell
kubectl get pods -n argocd
kubectl get services -n argocd
```

Wait for the Argo CD pods to become Ready. If a pod is still starting, inspect it:

``` powershell
kubectl describe pod <pod-name> -n argocd
```

### 5.5 Access the Argo CD Dashboard

For a local Minikube setup, use port forwarding:

``` powershell
kubectl port-forward svc/argocd-server -n argocd 8080:443
```

Keep this PowerShell window open and browse to:

`https://localhost:8080`

The browser may display a certificate warning because the local Argo CD endpoint uses a self-signed certificate. Only proceed if this is the local cluster you intentionally configured.

### 5.6 Retrieve the Initial Admin Password

In a second PowerShell window, run:

``` powershell
$secret = kubectl get secret argocd-initial-admin-secret -n argocd -o jsonpath="{.data.password}"
[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($secret))
```

Log in with:

- Username: `admin`
- Password: the value returned by the command above

Change the initial admin password after first login. Do not save the initial password in Git or include it in screenshots or documentation.

------------------------------------------------------------------------

## 6. Configure Argo CD Access to the GitHub Repository

### 6.1 Repository Details

The screenshots show the repository configuration:

  Setting                   Value                                               
  ------------------------  ----------------------------------------------------
  Repository URL            `https://github.com/rushi1209-svg/Microservices.git`
  Branch / target revision  `main`                                              
  Argo CD namespace         `argocd`                                            
  Repository secret name    `microservices-repo`                                
  Secret type label         `argocd.argoproj.io/secret-type: repository`        
  Repository type           `git`                                               
  Username shown            `rushi1209-svg`                                     

The screenshot shows the `stringData` section beginning with the repository type, URL and username. It does not show the complete password value. Do not copy any credential into this POC.

### 6.2 Public and Private Repository Access

If the repository is public, Argo CD can generally access it without repository credentials.

If the repository is private, create a GitHub Personal Access Token (PAT) with the minimum repository access required to read its contents. Store it as a Kubernetes Secret in the `argocd` namespace. Do not commit a real token to Git.

### 6.3 Create a Repository Secret for a Private Repository

One option is to create the secret through PowerShell without putting the token in a YAML file:

``` powershell
$githubUser = "rushi1209-svg"
$githubToken = Read-Host "Enter GitHub token" -AsSecureString
$tokenPtr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($githubToken)
try {
    $plainToken = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($tokenPtr)
    kubectl create secret generic microservices-repo -n argocd `
      --from-literal=type=git `
      --from-literal=url=https://github.com/rushi1209-svg/Microservices.git `
      --from-literal=username=$githubUser `
      --from-literal=password=$plainToken
    kubectl label secret microservices-repo -n argocd `
      argocd.argoproj.io/secret-type=repository --overwrite
}
finally {
    [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($tokenPtr)
    Remove-Variable plainToken -ErrorAction SilentlyContinue
    Remove-Variable githubToken -ErrorAction SilentlyContinue
}
```

This command creates a repository credential secret in the cluster. Treat the token as sensitive even when entered interactively. If the secret already exists, update it deliberately rather than creating duplicate credentials.

### 6.4 Example Repository Secret YAML (Template Only)

![Argo CD GitHub repository Secret example](POC_02_GitHub_Actions_ArgoCD_assets/04-argocd-github-repository-secret-example.png)

The screenshot shows a repository Secret with `stringData`. The following is a template only; replace the placeholder locally and do not commit a real credential:

``` yaml
apiVersion: v1
kind: Secret
metadata:
  name: microservices-repo
  namespace: argocd
  labels:
    argocd.argoproj.io/secret-type: repository
stringData:
  type: git
  url: https://github.com/rushi1209-svg/Microservices.git
  username: <github-username>
  password: <github-personal-access-token>
```

For safer handling, prefer creating the secret interactively as shown above or use an approved secret-management solution. Ensure `github-repo-secret.yaml` is excluded from Git if it contains credentials. A `.gitignore` rule does not remove a file that was already committed; remove it from tracking and rotate any credential that was exposed.

------------------------------------------------------------------------

## 7. Argo CD Application Manifest

### 7.1 Application Configuration

![Argo CD Application manifest showing repository URL, main branch, k8s path and automated sync settings](POC_02_GitHub_Actions_ArgoCD_assets/03-argocd-application-manifest.png)

**File:** `argocd/application.yaml`

The Application manifest shown in the screenshot is:

``` yaml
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
    path: k8s
  destination:
    server: https://kubernetes.default.svc
    namespace: default
  syncPolicy:
    automated:
      prune: true
      selfHeal: true
```

### 7.2 Detailed Explanation

  Manifest instruction                Description                                                                      
  ----------------------------------  ---------------------------------------------------------------------------------
  `apiVersion: argoproj.io/v1alpha1`  Specifies the Argo CD Application API version.                                   
  `kind: Application`                 Defines an Argo CD Application resource.                                         
  `metadata.name`                     Names the Application `microservices-demo`.                                      
  `metadata.namespace`                Creates the Application in the `argocd` namespace.                               
  `spec.project: default`             Associates the Application with the default Argo CD project.                     
  `source.repoURL`                    Specifies the GitHub repository containing the Kubernetes manifests.             
  `source.targetRevision: main`       Specifies the Git branch Argo CD monitors.                                       
  `source.path: k8s`                  Specifies the directory containing the Kubernetes manifest files.                
  `destination.server`                Targets the Kubernetes cluster in which Argo CD is running.                      
  `destination.namespace: default`    Deploys the application resources into the `default` namespace.                  
  `syncPolicy.automated`              Enables automated synchronization.                                               
  `prune: true`                       Removes managed resources that are no longer present in the desired Git state.   
  `selfHeal: true`                    Reconciles supported live-cluster changes back to the Git-declared desired state.

### 7.3 Why the `path: k8s` Setting Matters

The repository root contains the `k8s/` folder. The four Kubernetes manifests are inside that folder:

- `user-deployment.yaml`
- `user-service.yaml`
- `order-deployment.yaml`
- `order-service.yaml`

Therefore, the Argo CD Application must use `path: k8s`. Setting the path to a folder that does not exist in the repository causes manifest generation to fail.

### 7.4 Apply the Application Manifest

From the project root, run:

``` powershell
kubectl apply -f .\argocd\application.yaml
```

Check the Application:

``` powershell
kubectl get applications -n argocd
kubectl describe application microservices-demo -n argocd
```

------------------------------------------------------------------------

## 8. Deploy and Reconcile the Microservices

### 8.1 Kubernetes Manifests

The Application reads the Kubernetes manifests from `k8s/`. The repository layout shown in the screenshot contains two Deployment manifests and two Service manifests:

``` text
k8s/
├── order-deployment.yaml
├── order-service.yaml
├── user-deployment.yaml
└── user-service.yaml
```

The image references previously configured for the two services are:

- `rushi1209/user_service:latest`
- `rushi1209/order-service:latest`

The Deployment manifests use `imagePullPolicy: Always`. Ensure the referenced images and tags exist in Docker Hub and are accessible to the cluster.

### 8.2 Initial Deployment

Once the Argo CD Application is created, Argo CD reads the manifests from Git. With automated sync enabled, it applies the desired resources to the destination cluster and namespace.

Verify from PowerShell:

``` powershell
kubectl get deployments -n default
kubectl get pods -n default
kubectl get services -n default
```

### 8.3 How a Code Change Moves Through the Pipeline

1. A developer changes User Service or Order Service source code.
2. The change is committed and pushed to `main`.
3. GitHub Actions starts because the changed path matches the workflow trigger.
4. The workflow builds the changed microservice image(s) as defined by the workflow.
5. The workflow pushes `latest` and commit-SHA image tags to Docker Hub.
6. The Kubernetes Deployment image reference in Git must be updated if the cluster should use the new image version.
7. Argo CD detects the Git change in the `k8s/` directory.
8. Argo CD synchronizes the Kubernetes resources.
9. Kubernetes performs the rollout and starts Pods using the image reference in the Deployment manifest.

**Important distinction:** Argo CD watches the Git repository and the `k8s/` path; it does not watch Docker Hub tags. The updated workflow makes a Git commit after pushing the images. That commit changes the two Deployment image references to the new SHA tags. This Git change is what Argo CD detects and synchronizes.

------------------------------------------------------------------------

## 9. Automated Sync, Prune and Self-Heal

### 9.1 Automated Sync

With automated sync enabled, Argo CD can apply changes found in the Git repository without requiring a manual Sync action in the dashboard.

### 9.2 Prune

With `prune: true`, Argo CD can delete resources that it manages when those resources are removed from the desired manifests in Git.

### 9.3 Self-Heal

With `selfHeal: true`, Argo CD attempts to restore the live cluster to the desired configuration in Git when managed resources are changed directly in the cluster.

These settings make Git the source of truth for the resources managed by this Application. Exercise care when removing manifests because pruning can delete their corresponding cluster resources.

------------------------------------------------------------------------

## 10. Argo CD Dashboard Verification

### 10.1 Dashboard Resources

The supplied dashboard screenshot shows Argo CD version `v3.6.4` and the Resources view. It displays these four resources in the `default` namespace:

  Resource kind  Resource name    Health   Sync  
  -------------  ---------------  -------  ------
  Service        `order-service`  Healthy  Synced
  Deployment     `order-service`  Healthy  Synced
  Service        `user-service`   Healthy  Synced
  Deployment     `user-service`   Healthy  Synced

The screenshot therefore provides evidence that both microservices' Deployments and Services were reported as **Healthy** and **Synced** at the time the screenshot was captured.

![Argo CD dashboard showing Order Service and User Service resources as Healthy and Synced](POC_02_GitHub_Actions_ArgoCD_assets/06-argocd-dashboard-resources-healthy-synced.png)

### 10.2 Verify from the Kubernetes CLI

``` powershell
kubectl get applications -n argocd
kubectl get deployments -n default
kubectl get pods -n default
kubectl get services -n default
```

For more detailed Application status:

``` powershell
kubectl describe application microservices-demo -n argocd
```

For Pod troubleshooting:

``` powershell
kubectl describe pod <pod-name> -n default
kubectl logs <pod-name> -n default
```

Expected outcome: the Application should report `Synced` and `Healthy` when the Git desired state has been applied and the managed resources are healthy. Actual status must be confirmed in the running cluster.

------------------------------------------------------------------------

## 11. Troubleshooting

### 11.1 GitHub Actions Does Not Start

Check:

- The push was made to the `main` branch.
- At least one changed file matches the configured `paths`.
- The workflow file is under `.github/workflows/`.
- Manual execution is available through `workflow_dispatch`.

### 11.2 Docker Hub Authentication Fails

Check that the repository secrets are spelled exactly:

- `DOCKERHUB_USERNAME`
- `DOCKERHUB_TOKEN`

Confirm that the token is valid and has permission to push to the two Docker Hub repositories. Do not print or paste the token into logs or chat.

### 11.3 Docker Image Is Not Found

Verify the exact repository and tag in Docker Hub. From PowerShell:

``` powershell
docker pull rushi1209/user_service:latest
docker pull rushi1209/order-service:latest
```

A repository existing in Docker Hub does not guarantee that a particular tag has been pushed. Check the Tags page or pull the exact tag.

### 11.4 Argo CD Application Shows `ComparisonError`

Inspect the Application:

``` powershell
kubectl describe application microservices-demo -n argocd
```

Confirm:

- Repository URL is correct.
- Branch is `main`.
- Path is `k8s`.
- The Kubernetes YAML files exist in that folder.
- Argo CD can access the repository.

### 11.5 Application Is Synced but Workload Is Not Healthy

Check the Kubernetes resources:

``` powershell
kubectl get pods -n default
kubectl describe pod <pod-name> -n default
kubectl logs <pod-name> -n default
```

If the Pod reports an image-pull problem, verify the image name, repository, tag, registry visibility and image pull credentials if the repository is private.

### 11.6 Port-Forward Stops Working

Keep the port-forward command running in its PowerShell window:

``` powershell
kubectl port-forward svc/argocd-server -n argocd 8080:443
```

If the terminal is closed or the process stops, run the command again.

------------------------------------------------------------------------

## 12. Useful Verification Commands

``` powershell
# Check Minikube
minikube status
kubectl get nodes

# Check Argo CD components
kubectl get pods -n argocd
kubectl get services -n argocd

# Check Argo CD Application
kubectl get applications -n argocd
kubectl describe application microservices-demo -n argocd

# Check application resources
kubectl get deployments -n default
kubectl get pods -n default
kubectl get services -n default

# Open the Argo CD dashboard through port forwarding
kubectl port-forward svc/argocd-server -n argocd 8080:443
```

------------------------------------------------------------------------

## 13. Security Considerations

- Store Docker Hub credentials in GitHub Actions repository secrets.
- Do not commit Docker Hub tokens, GitHub PATs, passwords or Kubernetes Secret values.
- Use a GitHub PAT with the minimum repository permissions needed by Argo CD.
- Keep private repository credentials in the `argocd` namespace.
- Rotate any credential that has been committed or exposed.
- Change the initial Argo CD admin password after first login.
- Restrict access to the Argo CD dashboard and Kubernetes cluster.

------------------------------------------------------------------------

## 14. Expected Outcomes

After completing this POC:

1. GitHub Actions is configured to run on qualifying pushes to `main` or manual dispatch.
2. The workflow checks out the repository and sets up Docker Buildx.
3. The workflow authenticates to Docker Hub using GitHub Actions secrets.
4. User Service and Order Service images are built and pushed with `latest` and commit-SHA tags.
5. Argo CD is installed in the Minikube cluster in the `argocd` namespace.
6. The Argo CD dashboard is accessible through local port forwarding.
7. Argo CD is configured to monitor the GitHub repository, branch `main`, and path `k8s`.
8. The `microservices-demo` Application targets the in-cluster Kubernetes API and the `default` namespace.
9. Automated sync, prune and self-heal are enabled.
10. The supplied dashboard screenshot shows both Deployments and both Services as Healthy and Synced.

------------------------------------------------------------------------

## 15. Conclusion

This POC demonstrates a CI/CD implementation using GitHub Actions, Docker Hub, Kubernetes, Minikube and Argo CD.

GitHub Actions performs the CI portion by building and publishing the User Service and Order Service images. Argo CD performs the GitOps-based CD portion by monitoring the Kubernetes manifests stored in the `k8s/` directory and reconciling the cluster with the desired state in Git.

The Argo CD Application named `microservices-demo` monitors the `main` branch and uses automated synchronization, pruning and self-healing. The supplied dashboard screenshot records the Order Service and User Service Deployments and Services as Healthy and Synced.

The updated workflow publishes image tags, updates the Kubernetes Deployment manifests to the exact SHA tags, and commits those changes to Git. Argo CD detects the manifest commit and reconciles the Minikube cluster. This keeps Git as the source of truth for the desired deployment state.


------------------------------------------------------------------------

## 16. End-to-End CI/CD Deployment Procedure

### 16.1 One-Time Configuration

1. Confirm the GitHub repository contains the `User-service/`, `Order-service/`, `k8s/`, `argocd/`, and `.github/workflows/` directories.
2. Confirm that the Argo CD Application `microservices-demo` uses repository `https://github.com/rushi1209-svg/Microservices.git`, branch `main`, and path `k8s`.
3. Confirm the Application has automated sync, prune and self-heal enabled.
4. Add `DOCKERHUB_USERNAME` and `DOCKERHUB_TOKEN` as GitHub Actions repository secrets.
5. Ensure the workflow token has repository contents write permission.
6. Confirm both Docker Hub repositories exist and the workflow token can push to them.

### 16.2 Trigger a Deployment

From PowerShell, make a source-code change under `User-service/` or `Order-service/`, then commit and push it:

```powershell
git status
git add .
git commit -m "Update microservice application"
git push origin main
```

If Git rejects the push because the remote contains commits that are not local, synchronize first. Use `git pull --rebase origin main`, resolve any reported conflicts carefully, and then push.

### 16.3 Follow the GitHub Actions Run

1. Open the GitHub repository and select **Actions**.
2. Open the **Build and Push Microservices Images** run.
3. Confirm checkout, Buildx setup and Docker Hub login succeed.
4. Confirm both image build-and-push steps succeed.
5. Confirm **Update Kubernetes Manifests** prints the two new SHA image references.
6. Confirm **Commit and Push Manifest Changes** creates and pushes the manifest commit.

### 16.4 Verify the Git Manifest Commit

Open the repository's `k8s/user-deployment.yaml` and `k8s/order-deployment.yaml` files on branch `main`. Confirm each image uses the commit-SHA tag produced by the workflow. The image line must remain indented under its container definition.

### 16.5 Verify Argo CD Reconciliation

Open the Argo CD dashboard and select the `microservices-demo` Application. Wait for it to detect the new revision and complete synchronization. Confirm the Application is `Synced` and `Healthy`.

From PowerShell, verify the live resources:

```powershell
kubectl get applications -n argocd
kubectl get deployments -n default
kubectl get pods -n default
kubectl get services -n default
```

To confirm the image used by a Deployment:

```powershell
kubectl get deployment user-service -n default -o jsonpath="{.spec.template.spec.containers[*].image}"
kubectl get deployment order-service -n default -o jsonpath="{.spec.template.spec.containers[*].image}"
```

The exact Deployment names must match the names in the supplied Kubernetes manifests.

### 16.6 Expected Deployment Sequence

The complete sequence is:

```text
Source code push to main
        |
        v
GitHub Actions starts
        |
        v
Build and push User Service image
        |
        v
Build and push Order Service image
        |
        v
Update both Kubernetes Deployment image tags
        |
        v
Commit and push k8s manifest changes
        |
        v
Argo CD detects the new Git revision
        |
        v
Argo CD automated sync
        |
        v
Kubernetes Deployment rollout
        |
        v
New Pods run the commit-SHA images
```

**Important operational note:** GitHub Actions can complete successfully while Argo CD or Kubernetes still reports a deployment problem. CI success confirms that the images and manifest commit were produced. CD success must be verified separately in Argo CD and Kubernetes. A Pod can remain unhealthy if an image is unavailable, the tag is incorrect, or the application fails at runtime.

**End of updated POC 02**

