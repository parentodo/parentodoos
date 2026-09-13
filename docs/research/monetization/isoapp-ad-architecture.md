```mermaid
flowchart LR
  subgraph iOS_App[iOS App]
    A1["User login<br/>Email captured"] --> A2["Consent orchestration<br/>GDPR/TCF + US opt-out + ATT decision"]
    A3["Parental events<br/>(calendar/tasks)"] --> A4["On-device segmentation<br/>map to taxonomies/cohorts"]
    A2 -->|ATT granted?| A5[Identifier mode enabled]
    A2 -->|ATT not granted| A6[Non-identifier mode only]
  end

  subgraph Publisher_Backend[Publisher Backend]
    B1["Email normalization + hashing<br/>(no raw PII to ad partners)"]
    B2["UID2 token service<br/>via Operator/Public/Private"]
    B3["Segment dictionary + QA<br/>(k-anon thresholds, sensitive filters)"]
  end

  A1 --> B1
  A5 --> B2
  A4 --> B3

  subgraph Ad_Stack[Ad Stack]
    C1["Ad Manager / Mobile Ads SDK<br/>PPID + PPS"]
    C2["Mediation / In-app exchange<br/>(MAX / ALX etc.)<br/>content_url + UID2 token"]
  end

  A6 -->|"PPS / cohort signals"| C1
  A4 -->|"PPS: IAB taxonomy IDs"| C1
  A5 -->|"PPID (if enabled) + IDFA (if applicable)"| C1
  A5 -->|"uid2_token (if applicable) + content_url"| C2

  subgraph Buyers[Programmatic Demand]
    D1["Google Demand + Authorized Buyers<br/>+ Open Bidding partners"]
    D2["DSPs integrated to in-app exchanges<br/>(e.g., TTD via ALX)"]
  end

  C1 --> D1
  C2 --> D2
```

## Related
- [[policies/product/service-overview]]
- [[research/product/growth-stack-research]]
