# AWS side of POC-07b (not applied)

Untested against a real account: Minikube has no AWS. What it creates:

- `microservices/<env>/db-credentials` and `microservices/infra/*` secret containers
  in Secrets Manager, **replicated to `dr_region`**. No values in Terraform/state.
- Optional automatic rotation for the database passwords (`rotation_lambda_arn`).
  The Lambda must change the password in AWS **and** in PostgreSQL (`ALTER ROLE`).
- An IAM role for External Secrets Operator limited to `microservices/*`.
- One IAM role per service per environment, bound with **EKS Pod Identity** to the
  ServiceAccount the Helm chart creates (`user-service`, `order-service`, ...).
  Permissions are per service (e.g. only `citizen-services` gets the S3 evidence bucket).

```
terraform init && terraform plan -var cluster_name=<eks-cluster>
aws secretsmanager put-secret-value --secret-id microservices/dev/db-credentials \
  --secret-string '{"password":"<value>"}'
```

## Switching the cluster from the local mock to real AWS
1. Install the EKS Pod Identity Agent add-on.
2. In `argocd/14-external-secrets.yaml` delete the `extraEnv` block (it points at Moto).
3. Delete `argocd/15-aws-mock.yaml` and `aws-mock/`.
4. The ClusterSecretStore and every ExternalSecret stay unchanged.
