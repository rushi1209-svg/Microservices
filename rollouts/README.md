# Rollouts config

`gatewayapi-rbac.yaml` gives the Argo Rollouts controller (and its Gateway API plugin)
permission to edit traffic weights on HTTPRoutes. Deployed by `argocd/08-rollouts-config.yaml`.

Canary strategy and analysis templates live in `helm/microservices/templates/`.
