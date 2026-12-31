# MSK and Flink: diagrams (Mermaid)

Mermaid versions of the diagrams in `docs/diagrams/msk-flink.pdf`, which has a longer
walkthrough. They render on GitHub and in VS Code with a Mermaid preview extension.
MSK and Flink are not part of the repo's design yet; see `docs/drafts.md`.

## 1. Amazon MSK architecture

```mermaid
flowchart LR
    subgraph VPC["AWS VPC (private subnets)"]
        subgraph MSK["MSK cluster (managed by AWS)"]
            B1["Broker AZ-a"]
            B2["Broker AZ-b"]
            B3["Broker AZ-c"]
            B1 <-->|replication| B2
            B2 <-->|replication| B3
        end
        SM[("Secrets Manager<br/>SCRAM credentials")]
        KMS["KMS key"]
    end
    P["Producers"] -->|"TLS 9096 SCRAM<br/>or 9098 IAM"| MSK
    MSK -->|"TLS"| C["Consumers"]
    SM -. "associated with cluster" .-> MSK
    KMS -. "encrypts secret" .-> SM
    MSK -->|"metrics"| CW["CloudWatch / Prometheus"]
```

## 2. Flink Kubernetes Operator workflow

```mermaid
sequenceDiagram
    autonumber
    participant G as Git / Argo CD
    participant K as Kubernetes API
    participant O as Flink Operator
    participant J as JobManager + TaskManagers
    participant S as S3 (checkpoints, savepoints)
    participant M as MSK

    G->>K: apply FlinkDeployment (image, jar, parallelism)
    K->>O: watch event
    O->>J: create JobManager and TaskManager pods
    J->>M: consume topic (Kafka connector)
    J->>S: periodic checkpoints (state)
    Note over G,O: Later: image or spec changes
    G->>K: update FlinkDeployment
    O->>J: trigger savepoint
    J->>S: write savepoint
    O->>J: stop job, redeploy new version
    S-->>J: restore from savepoint
    J->>M: resume from saved offsets
```
