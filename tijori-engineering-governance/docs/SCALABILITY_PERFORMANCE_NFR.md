# 07 — Scalability and Nonfunctional Requirements

## Design principles
Stateless horizontally replicable API, managed PostgreSQL, encrypted object storage, durable task queue, idempotent consumers, clear timeout/retry and circuit-breaker policies. Begin modular monolith; add infrastructure only on measured demand.

## Initial *proposed* SLOs (approve from measured baselines)
| Metric | Initial target / condition |
| --- | --- |
| API monthly availability | 99.9% for production, excludes agreed maintenance as documented |
| Simple authorized metadata read p95 | < 300 ms server-side under target test load |
| Simple authorized metadata read p99 | < 1000 ms under target test load |
| Error ratio | < 1% non-client errors under sustained nominal load |
| RPO | <= 1 hour for durable state |
| RTO | <= 4 hours for region/service recovery |
| Queue latency | define per job class; no blanket guarantee |
| Concurrent users / RPS | **TBD after baseline test**; do not fabricate |
| Encrypted file size | proposed cap must be tested by tier/device before approval |

These are design targets, **not measured results or commitments**. Benchmark load profiles for 1k/10k/100k/1M families with explicit active-use assumptions, records/family, concurrency, file size, peak uploads and geographic latency.

## Load-testing playbook
- Set user journeys: login, list families, read record, create ciphertext, upload/download 10–50 MB encrypted files, share/revoke, bulk notification.
- Load in stages: baseline, expected peak, 2× expected peak, spike, soak, degraded dependency, restore.
- Measure p50/p95/p99, throughput, timeouts, DB connections/locks/query plans, memory, CPU, cost per 1k active families, queue backlog and mobile battery/crypto speed.
- Tests must use synthetic data and disabled external side effects; no personal content in telemetry.

## Capacity and resilience
Separate autoscale policy for API/workers; reserved DB connection capacity; pooler consideration; bounded backpressure; CDN only for appropriate nonsecret assets; encryption means server cannot cache/search plaintext. Restore rehearsals and multi-AZ resilience according to budget and risk.

## Release performance gate
Reject material regression (e.g., >20% p95 on agreed baseline) unless acknowledged via ADR. Define budget thresholds from real load test evidence, not optimistic estimates.
