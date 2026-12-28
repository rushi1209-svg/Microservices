# Placeholder processor image

A stub that serves `/healthz` and `/metrics` so the chart, Argo CD and dashboards can
be tested before the real processors exist. It does not consume Kafka.

Build one image per processor (all identical), tagged with the repo commit SHA:

    sha=$(git rev-parse HEAD)
    for p in normaliser raw-archiver ngsi-ld-mapper history-writer; do
      docker build -t rushi1209/$p:$sha processors/_stub
      minikube image load rushi1209/$p:$sha
    done

Set `STUB_SIMULATE=true` (a `config:` entry in the values file) to emit fake traffic.
