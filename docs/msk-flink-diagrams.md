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

## 3. MSK and Flink together

```mermaid
flowchart LR
    SRC["Producers"] --> T1[("MSK topic<br/>input")]
    subgraph EKS["EKS cluster"]
        OP["Flink Operator"]
        subgraph JOB["FlinkDeployment"]
            JM["JobManager"]
            TM["TaskManagers<br/>windows, joins, state"]
        end
        OP -->|manages| JOB
    end
    T1 --> TM
    TM --> T2[("MSK topic<br/>output")]
    TM --> DB[("PostgreSQL / S3")]
    TM -. "checkpoints" .-> S3[("S3 state store")]
    GIT["Git + Argo CD"] -->|"FlinkDeployment YAML"| OP
```

## 4. Fit to this project

```mermaid
flowchart LR
    RAW[("raw.events.v1")] --> N["normaliser"]
    N --> NORM[("normalised.events.v1")]
    NORM --> M["ngsi-ld-mapper"]
    M --> ENT[("ngsi-ld.entities.v1")]
    ENT --> HW["history-writer"]
    HW --> DB[("PostgreSQL")]
    RAW --> RA["raw-archiver"] --> S3[("object storage")]

    ESO["External Secrets<br/>AWS Secrets Manager"] -. "SASL creds" .-> N
    KEDA["KEDA"] -- "reads lag, scales" --> N

    FL["Flink job (not in repo,<br/>only if stateful logic is needed)"]:::future
    NORM -.-> FL -.-> ENT

    classDef future stroke-dasharray: 5 5,stroke:#999,color:#666
```

Solid lines exist today. The Kafka broker behind the topics is still a placeholder (O1, O2);
it could be Amazon MSK or Strimzi (`docs/kafka-options.md`).
