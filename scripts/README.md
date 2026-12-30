# Scripts

| Script | Runs on | Purpose |
|---|---|---|
| `start-local-cluster.ps1` | Windows, local | Brings the Minikube dev cluster back after a reboot (Docker, Minikube, Moto seed, tunnel). Idempotent. |
| `aws-mock-seed.sh` | local | Seeds the Moto AWS mock with the secrets the cluster reads. |
| `prod-slo-check.sh` | CI self-hosted runner | Post-deploy 5xx ratio and p95 latency check for one prod service. Needs `kubectl` and `jq`. |

`prod-slo-check.sh` is configured through environment variables (`WINDOW`, `MAX_5XX_RATIO`,
`P95_THRESHOLD_MS`, `PROD_NAMESPACE`); see the header of the script.
