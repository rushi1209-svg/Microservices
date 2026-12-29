#!/usr/bin/env bash
# Lints and renders every chart with every values file that deploys it, so a
# template or values mistake fails in CI and not in Argo CD after the merge.
# Used by pr-checks.yaml (pull requests) and helm-lint.yaml (pushes to main).
# Needs only the helm CLI and the repository checkout.
set -euo pipefail

for values in helm/microservices/values-0*.yaml; do
  echo "::group::microservices + $values"
  helm lint helm/microservices -f "$values"
  helm template ci helm/microservices -f "$values" > /dev/null
  echo "::endgroup::"
done

for values in helm/processor/values/*.yaml; do
  echo "::group::processor + $values"
  helm lint helm/processor -f "$values"
  helm template ci helm/processor -f "$values" > /dev/null
  echo "::endgroup::"

  # autoscaling is off in the values files, so the KEDA ScaledObject template would
  # never be rendered above. Render it on, and require it to produce the object.
  echo "::group::processor + $values (autoscaling on)"
  helm template ci helm/processor -f "$values" --set autoscaling.enabled=true \
    --set autoscaling.kafka.sasl=scram_sha512 | grep -q '^kind: ScaledObject$' \
    || { echo "::error::$values: autoscaling.enabled=true rendered no ScaledObject"; exit 1; }
  echo "::endgroup::"
done
