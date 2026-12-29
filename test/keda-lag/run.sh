#!/usr/bin/env bash
# Proves lag-based autoscaling end to end on a cluster with KEDA installed
# (argocd/22-keda.yaml): lag rises -> pods scale out -> lag drains -> pods scale in.
#
# It deploys a throwaway SASL Kafka and a deliberately slow consumer (1 msg/s per
# pod) into namespace keda-test, renders the ScaledObject from the REAL chart
# (helm/processor/templates/scaledobject.yaml), floods the topic, then watches.
# Exit 0 = scaled out above the minimum, lag drained, scaled back to the minimum.
#
# Usage: test/keda-lag/run.sh          (KEEP=1 to leave keda-test in place)
set -euo pipefail
export MSYS_NO_PATHCONV=1                      # Git Bash on Windows: don't rewrite /opt/... paths
cd "$(dirname "$0")/../.."
NS=keda-test; K="kubectl -n $NS"
MIN=1 MAX=6 MSGS=400 TIMEOUT=480

cleanup() { [ "${KEEP:-0}" = 1 ] || kubectl delete ns "$NS" --wait=false >/dev/null 2>&1 || true; }
trap cleanup EXIT

kubectl get crd scaledobjects.keda.sh >/dev/null || { echo "KEDA is not installed"; exit 2; }

echo "== Kafka (SASL/PLAIN) + topic with $MAX partitions"
kubectl apply -f test/keda-lag/kafka.yaml >/dev/null
$K rollout status deploy/kafka --timeout=240s
$K exec deploy/kafka -- sh -c 'cat > /tmp/client.properties <<EOT
security.protocol=SASL_PLAINTEXT
sasl.mechanism=PLAIN
sasl.jaas.config=org.apache.kafka.common.security.plain.PlainLoginModule required username="lagtest" password="lagtest-secret";
EOT
for i in 1 2 3 4 5 6 7 8 9 10; do
  /opt/kafka/bin/kafka-topics.sh --bootstrap-server localhost:9092 --command-config /tmp/client.properties \
    --create --if-not-exists --topic lag.test --partitions '"$MAX"' --replication-factor 1 >/dev/null 2>&1 && break; sleep 3; done'

lag() { $K exec deploy/kafka -- sh -c '/opt/kafka/bin/kafka-consumer-groups.sh --bootstrap-server localhost:9092 --command-config /tmp/client.properties --describe --group lagtest 2>/dev/null | awk "\$2==\"lag.test\"{s+=\$6} END{print s+0}"'; }

echo "== Consumer + ScaledObject rendered from helm/processor"
kubectl apply -f test/keda-lag/consumer.yaml >/dev/null
$K rollout status deploy/lagtest --timeout=120s
helm template lagtest helm/processor -s templates/scaledobject.yaml \
  --set image.repository=x --set image.tag=y --set kafka.credentials.remoteKey=x \
  --set kafka.bootstrapServers=kafka.$NS.svc.cluster.local:9092 --set config.INPUT_TOPIC=lag.test \
  --set autoscaling.enabled=true --set autoscaling.minReplicas=$MIN --set autoscaling.maxReplicas=$MAX \
  --set autoscaling.lagThreshold=20 --set autoscaling.kafka.sasl=plaintext \
  --set autoscaling.kafka.offsetResetPolicy=earliest \
  --set autoscaling.behavior.scaleDown.stabilizationWindowSeconds=30 | $K apply -f - 2>&1 | grep -v -i warning
$K wait scaledobject/lagtest --for=condition=Ready --timeout=90s

produce() { $K exec deploy/kafka -- sh -c 'M=$(head -c 3000 /dev/zero | tr "\0" x); yes "$M" | head -'"$1"' | /opt/kafka/bin/kafka-console-producer.sh --bootstrap-server localhost:9092 --producer.config /tmp/client.properties --topic lag.test' 2>&1 | grep -v -i warn || true; }
echo "== Warm-up message so the group has a committed offset"
produce 1; sleep 10

echo "== Flooding topic with $MSGS messages"
produce $MSGS
T0=$(date +%s); peak=0; scaled_out=0
while :; do
  el=$(( $(date +%s) - T0 ))
  l=$(lag); r=$($K get deploy lagtest -o jsonpath='{.spec.replicas}')
  printf "t+%3ss  lag=%-4s replicas=%s\n" "$el" "$l" "$r"
  [ "$r" -gt "$peak" ] && peak=$r
  [ "$r" -gt "$MIN" ] && scaled_out=1
  if [ "$scaled_out" = 1 ] && [ "$l" = 0 ] && [ "$r" = "$MIN" ]; then
    echo "PASS: scaled out to $peak replicas, lag drained to 0, scaled back in to $MIN"; exit 0
  fi
  [ "$el" -gt "$TIMEOUT" ] && { echo "FAIL: timeout (peak=$peak, lag=$l, replicas=$r)"; exit 1; }
  sleep 10
done
