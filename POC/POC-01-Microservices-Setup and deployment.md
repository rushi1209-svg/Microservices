# POC 01: Microservices Deployment Using Docker and Kubernetes (Minikube)

## 1. Project Overview

### 1.1 Introduction

This Proof of Concept (POC) demonstrates the development,
containerization, and deployment of a microservices-based application
using Docker and Kubernetes.

The project consists of two independent microservices:

-   **User Service:** Handles user-related application functionality.
-   **Order Service:** Handles order-related application functionality.

Both microservices are containerised using Docker and deployed on a
local Kubernetes cluster using Minikube.

Kubernetes Deployments manage the application Pods, while Kubernetes
Services provide network access to the deployed microservices.

### 1.2 Project Objectives

The main objectives of this POC are:

-   Understand microservices architecture.
-   Install and configure Docker Desktop.
-   Install Kubernetes CLI (kubectl).
-   Install and configure Minikube.
-   Build Docker images for both microservices.
-   Load Docker images into Minikube.
-   Create Kubernetes Deployment and Service YAML files.
-   Deploy both microservices on Kubernetes.
-   Verify application Pods, Deployments and Services.
-   Access the deployed microservices.
-   Perform application scaling.
-   Monitor application logs and troubleshoot issues.

### 1.3 Technologies Used

- Docker Desktop:  Container runtime
  - Docker      :  Build and manage container images
  - Kubernetes  :  Container orchestration
  - Minikube    :  Local Kubernetes cluster
  - kubectl     :  Kubernetes command-line interface
  - YAML        :  Kubernetes resource configuration
  - PowerShell  :  Execute installation and deployment commands
  - GitHub      :  Source code management
  
## 2. Project Architecture

The application consists of two independent microservices deployed on a
local Kubernetes cluster.

### 2.1 Architecture Components

1.  User Service
2.  Order Service
3.  Docker Images
4.  Kubernetes Deployments
5.  Kubernetes Pods
6.  Kubernetes Services
7.  Minikube Cluster

### 2.2 Architecture Flow

``` text
                Developer
                    |
              Source Code
                    |
             +------+------+
             |             |
        User Service   Order Service
             |             |
          Dockerfile    Dockerfile
             |             |
        Docker Image   Docker Image
             |             |
             +------+------+
                    |
              Minikube Cluster
                    |
                Kubernetes
                    |
          +---------+---------+
          |                   |
     User Deployment     Order Deployment
          |                   |
       User Pods           Order Pods
          |                   |
      User Service        Order Service
          |                   |
          +---------+---------+
                    |
               Application
                  Access
```

------------------------------------------------------------------------

## 3. Prerequisites

Before starting the implementation, ensure the following prerequisites
are available:

-   Windows operating system.
-   PowerShell.
-   Internet connectivity.
-   Docker Desktop installed.
-   Docker Desktop running with the Docker engine available.
-   Sufficient system resources for Minikube.

### 3.1 Install Docker Desktop

Docker Desktop is required to run containers and provide the Docker
driver for Minikube.

Installation steps:

1.  Download Docker Desktop from the official website.
2.  Install Docker Desktop.
3.  Start Docker Desktop.
4.  Verify that the Docker engine is running.

Official download:

https://www.docker.com/products/docker-desktop/

### 3.2 Verify Docker Installation

Open PowerShell and execute:

``` powershell
docker version
```

Expected result:

Docker client and server version information should be displayed.

------------------------------------------------------------------------

## 4. Minikube and Kubernetes Installation

### 4.1 Install kubectl

Execute the following command in PowerShell:

``` powershell
winget install Kubernetes.kubectl
```

kubectl is the Kubernetes command-line tool used to communicate with the
Kubernetes cluster.

### 4.2 Install Minikube

Execute:

``` powershell
winget install Kubernetes.minikube
```

Minikube provides a local Kubernetes cluster for development and
testing.

### 4.3 Verify Installation

Check kubectl:

``` powershell
kubectl version --client
```

Check Minikube:

``` powershell
minikube version
```

### 4.4 Configure Docker as Minikube Driver

Configure Minikube to use Docker as its driver:

``` powershell
minikube config set driver docker
```

### 4.5 Start Minikube Cluster

Start the Kubernetes cluster with the following resources:

``` powershell
minikube start --driver=docker --cpus=4 --memory=8192
```

Configuration:

-   Driver: Docker
-   CPU: 4 cores
-   Memory: 8192 MB

### 4.6 Verify Kubernetes Cluster

Check Kubernetes nodes:

``` powershell
kubectl get nodes
```

Check all Pods across namespaces:

``` powershell
kubectl get pods -A
```

Expected result:

The Minikube node should be visible, and Kubernetes system Pods should
be running.

### 4.7 Enable Minikube Add-ons

Enable the Ingress add-on:

``` powershell
minikube addons enable ingress
```

Enable Metrics Server:

``` powershell
minikube addons enable metrics-server
```

These add-ons provide ingress functionality and resource metrics
support.

### 4.8 Launch Kubernetes Dashboard

Execute:

``` powershell
minikube dashboard
```

The Kubernetes Dashboard opens through a browser and provides a
graphical interface for monitoring Kubernetes resources.

------------------------------------------------------------------------

## 5. Verify Docker and Minikube

Before creating Docker images, verify all required tools.

Execute the following commands in PowerShell:

``` powershell
docker version
minikube version
kubectl version --client
```

Ensure Docker Desktop is running and the Minikube cluster is available.

------------------------------------------------------------------------

## 6. Dockerfile Creation and Containerization

### 6.1 Introduction

Docker is used to package each microservice and its dependencies into a
container image.

Separate Dockerfiles are maintained for the User Service and Order
Service.

Project structure:

``` text
Microservices/
|
|-- User-service/
|   |-- app.js
|   |-- Dockerfile
|   |-- package.json
|
|-- Order-service/
|   |-- app.js
|   |-- Dockerfile
|   |-- package.json
|
|-- k8s/
```

### 6.2 User Service Dockerfile

**File location:** `User-service/Dockerfile`

**Dockerfile configuration:**

``` dockerfile
FROM node:18-alpine

WORKDIR /app

COPY package*.json ./

RUN npm install

COPY . .

EXPOSE 3000

CMD ["node", "app.js"]
```

**Explanation of Dockerfile instructions:**

  ---------------------------------------------------------------------
  Instruction:                                      Description
  ------------------------------ ----------------------------------
`FROM node:18-alpine`             Uses Node.js version 18 with
                                  Alpine Linux as the base image.

`WORKDIR /app`                    Sets `/app` as the working
                                  directory inside the container.

`COPY package*.json ./`           Copies package.json and
                                  package-lock.json, if present,
                                  into the container.

`RUN npm install`                 Installs the Node.js application
                                  dependencies.

`COPY . .`                        Copies the remaining application
                                  source files into the container.

`EXPOSE 3000`                     Documents that the User Service
                                  listens on port 3000.

`CMD ["node", "app.js"]`          Starts the User Service application.

**Working:**

When Docker builds this image, it creates an environment with Node.js,
installs the required npm dependencies and copies the application code.
When the container starts, Node.js executes `app.js`.

### 6.3 Order Service Dockerfile

**File location:** `Order-service/Dockerfile`

**Dockerfile configuration:**

``` dockerfile
FROM node:18-alpine

WORKDIR /app

COPY package*.json ./

RUN npm install

COPY . .

EXPOSE 3001

CMD ["node", "app.js"]
```

**Explanation of Dockerfile instructions:**

  ---------------------------------------------------------------------
  Instruction:                        Description
  ----------------------------- ----------------------------------
  `FROM node:18-alpine`           Uses Node.js version 18 with
                                  Alpine Linux as the base image.

`WORKDIR /app`                    Sets `/app` as the working
                                  directory inside the container.

`COPY package*.json ./`           Copies the package configuration
                                  files into the container.

`RUN npm install`                 Installs the dependencies required
                                  by the Order Service.

`COPY . .`                        Copies the Order Service
                                  application source code.

`EXPOSE 3001`                     Documents that the Order Service
                                  listens on port 3001.

`CMD ["node", "app.js"]`          Starts the Order Service
                                  application.

---------------------------------------------------------------------

The Dockerfile defines how the application image is built. The Docker
Hub repository name and tag are assigned when the image is built using
`docker build -t`; they are not configured inside the Dockerfile.

**Working:**

The Dockerfile creates an independent container image for the Order
Service. The application starts using Node.js and listens on port 3001.

### 6.4 Build Docker Images

Run the following commands from the project root directory.

Build User Service:

``` powershell
docker build -t rushi1209/user_service:latest ./User-service
```

Build Order Service:

``` powershell
docker build -t rushi1209/order-service:latest ./Order-service
```

Explanation:

-   `docker build`: Builds a Docker image.
-   `-t`: Assigns a name and tag.
-   `rushi1209/user_service:latest`: User Service Docker Hub image name
    and tag.
-   `rushi1209/order-service:latest`: Order Service Docker Hub image
    name and tag.

The Docker Hub username is `rushi1209`. The repository names are
`user_service` and `order-service`, respectively.

### 6.5 Log in to Docker Hub and Push Images

Log in to Docker Hub:

``` powershell
docker login -u rushi1209
```

Push User Service:

``` powershell
docker push rushi1209/user_service:latest
```

Push Order Service:

``` powershell
docker push rushi1209/order-service:latest
```

Wait until both commands complete successfully. The images must exist in
the corresponding Docker Hub repositories before Kubernetes can pull
them.

### 6.6 Verify Docker Images

Execute:

``` powershell
docker images
```

Both Docker images should appear in the image list.

  Image                     Tag
  ------------------------- --------
  - rushi1209/user_service    latest 
  - rushi1209/order-service   latest

### 6.7 Verify Docker Images

Execute:

``` powershell
docker images
```

Both Docker images should appear in the image list.

  Image           Tag
  --------------- -----
  - user-service    v1
  - order-service   v1

------------------------------------------------------------------------

## 7. Make Docker Hub Images Available to Minikube

### 7.1 Introduction

The Docker images are published to Docker Hub. Kubernetes can pull these
images directly from Docker Hub when it creates the application Pods.

The image references used by Kubernetes are:

-   `rushi1209/user_service:latest`
-   `rushi1209/order-service:latest`

Because the Deployment files use `imagePullPolicy: Always`, Kubernetes
checks Docker Hub when starting the containers.

### 7.2 Verify Docker Hub Images

You can test that both images are available by pulling them from Docker
Hub:

``` powershell
docker pull rushi1209/user_service:latest
docker pull rushi1209/order-service:latest
```

Both commands should complete successfully. The Minikube cluster will
pull the same images when the Deployments are created or restarted.

------------------------------------------------------------------------

## 8. Kubernetes Deployment YAML Configuration

### 8.1 Introduction

Kubernetes Deployments manage application Pods and ensure that the
required number of replicas are running.

Separate Deployment YAML files are maintained for each microservice.

### 8.2 User Service Deployment YAML

**File name:** `user-deployment.yaml`

**Configuration:**

``` yaml
apiVersion: apps/v1
kind: Deployment

metadata:
  name: user-service

spec:
  replicas: 2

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
        image: rushi1209/user_service:latest
        imagePullPolicy: Always

        ports:
        - containerPort: 3000
```

**Detailed explanation:**

  ---------------------------------------------------------------------
  Field:                              Description
  ---------------------------------- ----------------------------------
`apiVersion: apps/v1`              Specifies the Kubernetes API
                                  version used for Deployment.

`kind: Deployment`                 Defines the Kubernetes resource as
                                  a Deployment.

`metadata.name`                    Names the Deployment
                                  `user-service`.

`spec.replicas: 2`                 Creates two User Service Pod
                                  replicas.

`selector.matchLabels`             Identifies Pods belonging to this
                                  Deployment.

`template.metadata.labels`         Assigns the label
                                  `app: user-service` to created
                                  Pods.

`containers`                       Defines the application container
                                  configuration.

`name: user-service`               Names the container.

`image`                            Specifies the User Service Docker
                                  image.

`imagePullPolicy: Always`          Instructs Kubernetes to check the
                                  image registry whenever a
                                  container starts.

`containerPort: 3000              Specifies the container
                                  application port.
  ---------------------------------------------------------------------

**Working:**

When this Deployment is applied, Kubernetes creates two User Service
Pods.

The Deployment controller continuously monitors the Pods and maintains
the desired replica count.

### 8.3 Order Service Deployment YAML

**File name:** `order-deployment.yaml`

**Configuration:**

``` yaml
apiVersion: apps/v1
kind: Deployment

metadata:
  name: order-service

spec:
  replicas: 2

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
        image: rushi1209/order-service:latest
        imagePullPolicy: Always

        ports:
        - containerPort: 3001
```

**Detailed explanation:**

  ---------------------------------------------------------------------
  Field                              Description
  ---------------------------------- ----------------------------------
  `apiVersion: apps/v1`              Specifies the Kubernetes
                                     Deployment API version.

  `kind: Deployment`                 Defines the resource as a
                                     Deployment.

  `metadata.name`                    Names the Deployment
                                     `order-service`.

  `spec.replicas: 2`                 Creates two Order Service Pod
                                     replicas.

  `selector.matchLabels`             Selects Pods with the label
                                     `app: order-service`.

  `template.metadata.labels`         Assigns the Order Service label to
                                     the Pods.

  `containers`                       Defines the application container.

  `name: order-service`              Names the container.

  `image`                            Specifies the Order Service Docker
                                     image.

  `imagePullPolicy: Always`          Checks the registry for the image
                                     when starting the container.

  `containerPort: 3001`              Specifies the application port
                                     inside the container.
  ---------------------------------------------------------------------

**Working:**

Kubernetes creates two Order Service Pods using the specified Docker
image. The Deployment controller maintains the desired number of
replicas.

------------------------------------------------------------------------

## 9. Kubernetes Service YAML Configuration

### 9.1 Introduction

Kubernetes Services provide stable network connectivity to application
Pods.

Pods can be recreated or replaced, so their IP addresses may change. A
Kubernetes Service provides a stable endpoint and forwards traffic to
matching Pods.

In this project, two Services are configured:

-   User Service -- ClusterIP
-   Order Service -- NodePort

### 9.2 User Service YAML

**File name:** `user-service.yaml`

**Configuration:**

``` yaml
apiVersion: v1
kind: Service

metadata:
  name: user-service

spec:
  selector:
    app: user-service

  ports:
  - protocol: TCP
    port: 80
    targetPort: 3000

  type: ClusterIP
```

**Detailed explanation:**

  ---------------------------------------------------------------------
  Field                              Description
  ---------------------------------- ----------------------------------
  `apiVersion: v1`                   Specifies the Kubernetes core API
                                     version.

  `kind: Service`                    Defines the resource as a
                                     Kubernetes Service.

  `metadata.name`                    Names the Service `user-service`.

  `selector`                         Selects Pods labelled
                                     `app: user-service`.

  `protocol: TCP`                    Uses TCP for network
                                     communication.

  `port: 80`                         Exposes the Service on port 80
                                     inside the cluster.

  `targetPort: 3000`                 Forwards traffic to port 3000
                                     inside the User Service Pods.

  `type: ClusterIP`                  Exposes the Service internally
                                     within the Kubernetes cluster.
  ---------------------------------------------------------------------

**Working:**

The User Service uses ClusterIP, which means it is accessible from
within the Kubernetes cluster.

Traffic sent to port 80 of the Service is forwarded to port 3000 of the
selected User Service Pods.

### 9.3 Order Service YAML

**File name:** `order-service.yaml`

**Configuration:**

``` yaml
apiVersion: v1
kind: Service

metadata:
  name: order-service

spec:
  selector:
    app: order-service

  ports:
  - protocol: TCP
    port: 80
    targetPort: 3001

  type: NodePort
```

**Detailed explanation:**

  ---------------------------------------------------------------------
  Field                              Description
  ---------------------------------- ----------------------------------
  `apiVersion: v1`                   Specifies the Kubernetes core API
                                     version.

  `kind: Service`                    Defines the resource as a
                                     Kubernetes Service.

  `metadata.name`                    Names the Service `order-service`.

  `selector`                         Selects Pods labelled
                                     `app: order-service`.

  `protocol: TCP`                    Uses TCP for communication.

  `port: 80`                         Exposes the Service on port 80.

  `targetPort: 3001`                 Forwards traffic to port 3001
                                     inside the Order Service Pods.

  `type: NodePort`                   Exposes the Service through a port
                                     on the Kubernetes node.
  ---------------------------------------------------------------------

**Working:**

The Order Service uses NodePort to allow access from outside the
Kubernetes cluster.

Minikube provides a convenient way to access the Service through:

``` powershell
minikube service order-service --url
```

The returned URL can be opened in a browser to access the Order Service.

### 9.4 Comparison of Both Kubernetes Services

  Configuration      User Service           Order Service
  ------------------ ---------------------- ----------------------------
  Service name       user-service           order-service
  Service type       ClusterIP              NodePort
  Service port       80                     80
  Target port        3000                   3001
  Application port   3000                   3001
  Pod replicas       2                      2
  External access    Not directly exposed   Available through NodePort

### 9.5 Complete Application Traffic Flow

``` text
                  External User
                       |
                Minikube Node
                       |
                 NodePort Service
                       |
                 Order Service
                       |
                 Order Pods (2)
                       |
                 Container Port
                     3001


              Internal Cluster Traffic
                       |
                 ClusterIP Service
                       |
                  User Service
                       |
                   User Pods (2)
                       |
                 Container Port
                     3000
```

The User Service is exposed internally through ClusterIP, whereas the
Order Service is exposed through NodePort for external access through
Minikube.

### 9.6 Important Docker Image Configuration

The Deployment YAML files reference these Docker Hub images:

-   `rushi1209/user_service:latest`
-   `rushi1209/order-service:latest`

The Docker build commands use the same complete image names and tags:

-   `rushi1209/user_service:latest`
-   `rushi1209/order-service:latest`

The image name consists of the Docker Hub username, repository name and
tag.

-   `rushi1209`: Docker Hub username.
-   `user_service` and `order-service`: Docker Hub repository names.
-   `latest`: Image tag.

Before applying the Deployment YAML files, ensure that both images have
been pushed successfully to Docker Hub and that the repositories are
accessible to Kubernetes.

The `imagePullPolicy: Always` setting instructs Kubernetes to check the
registry whenever a container starts. Therefore, Minikube pulls the
images from Docker Hub instead of relying on locally loaded image names.

If a repository is private, Kubernetes must also be configured with an
appropriate image pull secret.

### 9.7 Summary

The Dockerfiles package each microservice independently. Kubernetes
Deployments run and manage two replicas of each application. Kubernetes
Services provide network access to the application Pods.

The configuration demonstrates:

-   Independent Docker containerization.
-   Kubernetes Deployment management.
-   Replica management.
-   Label-based Pod selection.
-   ClusterIP-based internal access.
-   NodePort-based external access.
-   Application port mapping between Services and containers.

------------------------------------------------------------------------

## 10. Deploy Microservices on Kubernetes

### 10.1 Deploy User Service

Apply the User Service Deployment:

``` powershell
kubectl apply -f .\k8s\user-deployment.yaml
```

Apply the User Service configuration:

``` powershell
kubectl apply -f .\k8s\user-service.yaml
```

### 10.2 Deploy Order Service

Apply the Order Service Deployment:

``` powershell
kubectl apply -f .\k8s\order-deployment.yaml
```

Apply the Order Service configuration:

``` powershell
kubectl apply -f .\k8s\order-service.yaml
```

Expected result:

Kubernetes should create the configured Deployments and Services.

Note: Execute the commands from the directory containing these YAML
files, or provide their correct relative paths.

------------------------------------------------------------------------

## 11. Verify Kubernetes Resources

After applying the YAML configurations, verify that all resources have
been created.

### 11.1 Verify Deployments

``` powershell
kubectl get deployments
```

This command displays the application Deployments and their replica
status.

### 11.2 Verify Pods

``` powershell
kubectl get pods
```

This command displays the application Pods and their status.

Expected status:

`Running`

### 11.3 Verify Services

``` powershell
kubectl get svc
```

This command displays the Kubernetes Services and their ports.

### 11.4 Verify Kubernetes Nodes

``` powershell
kubectl get nodes
```

This command verifies the availability of the Minikube node.

------------------------------------------------------------------------

## 12. Access the Deployed Microservices

### 12.1 Access Order Service

To access the Order Service through Minikube, execute:

``` powershell
minikube service order-service --url
```

Minikube returns a URL for accessing the Service.

Copy the returned URL and open it in a web browser.

Note: The Service must be configured to expose the application
correctly. The application must also have a suitable route to return a
response.

### 12.2 Access User Service

The User Service can similarly be accessed using:

``` powershell
minikube service user-service --url
```

Open the returned URL in a browser if the Service exposes an HTTP
endpoint.

------------------------------------------------------------------------

## 13. Scaling Microservices

### 13.1 Introduction

Kubernetes supports horizontal scaling by increasing or decreasing the
number of application Pod replicas.

In this POC, the User Service is scaled to five replicas.

### 13.2 Scale User Service

Execute:

``` powershell
kubectl scale deployment user-service --replicas=5
```

This command changes the desired number of User Service replicas to
five.

### 13.3 Verify Scaling

Execute:

``` powershell
kubectl get deployment
```

Verify the replica count.

Expected result:

The User Service Deployment should show five desired and available
replicas when all Pods are ready.

------------------------------------------------------------------------

## 14. Logs and Troubleshooting

Kubernetes provides commands to inspect application logs and diagnose
issues.

### 14.1 View Pod Logs

``` powershell
kubectl logs <pod-name>
```

Replace `<pod-name>` with the actual Pod name.

Purpose:

Displays application logs from the selected Pod.

### 14.2 Describe Pod

``` powershell
kubectl describe pod <pod-name>
```

Purpose:

Displays detailed information about the Pod, including:

-   Pod configuration.
-   Container information.
-   Scheduling information.
-   Events.
-   Error details.

### 14.3 Check Kubernetes Events

``` powershell
kubectl get events
```

Purpose:

Displays Kubernetes events that help identify deployment and scheduling
problems.

### 14.4 Additional Troubleshooting Commands

Check all Pods:

``` powershell
kubectl get pods -A
```

Check Deployments:

``` powershell
kubectl get deployments
```

Check Services:

``` powershell
kubectl get services
```

------------------------------------------------------------------------

## 15. Test NGINX Deployment

As an additional Kubernetes validation exercise, deploy an NGINX
container.

### 15.1 Create NGINX Deployment

``` powershell
kubectl create deployment nginx --image=nginx
```

### 15.2 Expose NGINX Deployment

``` powershell
kubectl expose deployment nginx --type=NodePort --port=80
```

### 15.3 Access NGINX Service

``` powershell
minikube service nginx
```

This command opens the NGINX Service through Minikube.

This test demonstrates basic Kubernetes Deployment, Service exposure and
application access.

------------------------------------------------------------------------

## 16. Delete Kubernetes Resources

### 16.1 Delete User Service Resources

``` powershell
kubectl delete -f user-deployment.yaml
kubectl delete -f user-service.yaml
```

### 16.2 Delete Order Service Resources

``` powershell
kubectl delete -f order-deployment.yaml
kubectl delete -f order-service.yaml
```

### 16.3 Delete the NGINX Deployment

``` powershell
kubectl delete service nginx
kubectl delete deployment nginx
```

### 16.4 Delete the Entire Minikube Cluster

If the complete local Kubernetes environment needs to be removed,
execute:

``` powershell
minikube delete
```

Note: This removes the Minikube cluster and its resources.

------------------------------------------------------------------------

## 17. Quick Deployment Workflow

The following commands summarize the main Docker and Kubernetes
deployment process.

### Step 1: Build Docker Images

``` powershell
docker build -t rushi1209/user_service:latest ./User-service
docker build -t rushi1209/order-service:latest ./Order-service
```

### Step 2: Push Images to Docker Hub

``` powershell
docker login -u rushi1209
docker push rushi1209/user_service:latest
docker push rushi1209/order-service:latest
```

### Step 3: Deploy User Service

``` powershell
kubectl apply -f .\k8s\user-deployment.yaml
kubectl apply -f .\k8s\user-service.yaml
```

### Step 4: Deploy Order Service

``` powershell
kubectl apply -f .\k8s\order-deployment.yaml
kubectl apply -f .\k8s\order-service.yaml
```

### Step 5: Verify Deployment

``` powershell
kubectl get deployments
kubectl get pods
kubectl get services
kubectl get nodes
```

### Step 6: Access Order Service

``` powershell
minikube service order-service --url
```

### Step 7: Scale User Service

``` powershell
kubectl scale deployment user-service --replicas=5
```

------------------------------------------------------------------------

## 18. Expected Outcomes

The expected outcomes of this POC are:

1.  Docker Desktop is installed and operational.
2.  kubectl and Minikube are installed successfully.
3.  Minikube Kubernetes cluster is running using Docker as its driver.
4.  Docker images are built for User Service and Order Service.
5.  Both images are loaded into Minikube.
6.  Kubernetes Deployment and Service resources are created.
7.  Both microservices are deployed on the Kubernetes cluster.
8.  Application Pods and Services can be verified using kubectl.
9.  The Order Service can be accessed through its Minikube Service URL,
    provided its application endpoint is configured.
10. User Service can be scaled to five replicas.
11. Kubernetes logs and events can be inspected for troubleshooting.

------------------------------------------------------------------------

## 19. Conclusion

This POC demonstrates containerising and deploying a microservices-based
application using Docker and Kubernetes.

Two independent microservices, User Service and Order Service, are
packaged into Docker images and deployed on a local Kubernetes cluster
using Minikube.

Kubernetes Deployments manage the application workloads, while Services
provide network access to the deployed Pods.

The implementation also demonstrates image management, application
scaling, resource verification, service access and troubleshooting using
Kubernetes CLI commands.

This POC establishes the foundation for further automation and GitOps
implementation using GitHub Actions and Argo CD.

**End of POC 01**
