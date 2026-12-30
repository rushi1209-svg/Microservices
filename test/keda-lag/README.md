# KEDA lag autoscaling test

`run.sh` proves Kafka-lag autoscaling end to end on a cluster with KEDA installed
(`argocd/22-keda.yaml`): lag rises, pods scale out, lag drains, pods scale in.
It uses a throwaway namespace `keda-test`.

```
test/keda-lag/run.sh          # KEEP=1 leaves keda-test in place
```

Exit code 0 means it scaled out, drained and scaled back to the minimum.
