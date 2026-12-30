# Microservices on Kubernetes (GitOps)

A small Smart City platform: two Node.js APIs (`User-service`, `Order-service`) and four
stream processors, deployed to Kubernetes with Helm and Argo CD across dev, stage and prod.

| Area | Where |
|---|---|
| Service code | `User-service/`, `Order-service/` |
| Helm charts | `helm/microservices`, `helm/processor` |
| Argo CD applications | `argocd/` |
| CI/CD pipeline | `.github/` (see `.github/README.md`) |
| Monitoring and alerts | `monitoring/` |
| Step-by-step write-ups | `POC/` (indexed in `docs/README.md`) |

Start with `docs/README.md` for the reading order.
