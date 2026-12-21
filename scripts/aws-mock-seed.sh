#!/usr/bin/env bash
# LOCAL ONLY. Copy the current value of each Kubernetes Secret into the Moto mock
# of AWS Secrets Manager, as one JSON secret per Kubernetes Secret.
# Run after Moto (re)starts, since it keeps everything in memory.
# Values travel cluster -> stdin -> Moto; nothing is written to disk or Git.
#
# Usage: scripts/aws-mock-seed.sh            # seed all
#        scripts/aws-mock-seed.sh <ns> <secret> <aws-name>   # one
set -euo pipefail
MAP=(
  "monitoring grafana-admin microservices/infra/grafana-admin"
  "monitoring grafana-postgres microservices/infra/grafana-postgres"
  "superset superset-env microservices/infra/superset-env"
  "order-simulator order-simulator microservices/infra/order-simulator"
  "monitoring alertmanager-config microservices/infra/alertmanager-config"
  "database postgres-credentials microservices/infra/postgres-credentials"
  "argo-rollouts argo-rollouts-notification-secret microservices/infra/rollouts-notification"
  "dev db-credentials microservices/dev/db-credentials"
  "stage db-credentials microservices/stage/db-credentials"
  "prod db-credentials microservices/prod/db-credentials"
)
[ $# -eq 3 ] && MAP=("$1 $2 $3")
PY='
import sys, json, base64, boto3
s = json.load(sys.stdin)
val = json.dumps({k: base64.b64decode(v).decode() for k, v in s["data"].items()})
c = boto3.client("secretsmanager", endpoint_url="http://127.0.0.1:5000", region_name="us-east-1",
                 aws_access_key_id="mock", aws_secret_access_key="mock")
try:
    c.create_secret(Name=sys.argv[1], SecretString=val); print("created", sys.argv[1], len(json.loads(val)), "keys")
except c.exceptions.ResourceExistsException:
    c.put_secret_value(SecretId=sys.argv[1], SecretString=val); print("updated", sys.argv[1], len(json.loads(val)), "keys")
'
for row in "${MAP[@]}"; do
  set -- $row
  kubectl -n "$1" get secret "$2" -o json | kubectl -n aws-mock exec -i deploy/moto -- python -c "$PY" "$3"
done
