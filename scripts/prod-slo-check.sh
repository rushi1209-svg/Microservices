#!/usr/bin/env bash
# Post-deploy SLO check for one service in prod: 5xx ratio and p95 latency over the
# last WINDOW, using the same Kong metrics as the canary AnalysisTemplates.
#
# usage: scripts/prod-slo-check.sh <order-service|user-service>
# Runs on the self-hosted runner (needs kubectl with access to the cluster, and jq).
# Prometheus is queried through the Kubernetes API proxy: no port-forward needed.
set -euo pipefail

svc="${1:?usage: prod-slo-check.sh <service>}"
ns="${PROD_NAMESPACE:-prod}"
window="${WINDOW:-5m}"
max_5xx="${MAX_5XX_RATIO:-0.01}"      # 1 %
max_p95_ms="${P95_THRESHOLD_MS:-500}"
prom_ns="${PROM_NAMESPACE:-monitoring}"
prom_svc="${PROM_SERVICE:-monitoring-kube-prometheus-prometheus}"

kong="httproute.${ns}.${svc}.0"   # same naming as the Rollout analysis args

query() {
  kubectl get --raw "/api/v1/namespaces/${prom_ns}/services/${prom_svc}:9090/proxy/api/v1/query?query=$(jq -rn --arg q "$1" '$q|@uri')" \
    | jq -r '.data.result[0].value[1] // "NaN"'
}

ratio=$(query "(sum(rate(kong_http_requests_total{exported_service=\"${kong}\",code=~\"5..\"}[${window}])) or vector(0)) / clamp_min((sum(rate(kong_http_requests_total{exported_service=\"${kong}\"}[${window}])) or vector(0)), 0.0001)")
p95=$(query "histogram_quantile(0.95, sum(rate(kong_request_latency_ms_bucket{exported_service=\"${kong}\"}[${window}])) by (le))")

echo "${svc}: 5xx ratio=${ratio} (max ${max_5xx}), p95=${p95} ms (max ${max_p95_ms})"

# NaN means no traffic in the window: same as the canary analysis, not a failure.
fail=0
awk -v v="$ratio" -v m="$max_5xx" 'BEGIN{exit !(v!="NaN" && v+0>m+0)}' && { echo "FAIL: 5xx ratio too high"; fail=1; }
awk -v v="$p95"   -v m="$max_p95_ms" 'BEGIN{exit !(v!="NaN" && v+0>=m+0)}' && { echo "FAIL: p95 latency too high"; fail=1; }
[ "$fail" -eq 0 ] && echo "SLO OK"
exit "$fail"
