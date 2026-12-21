# Alert query samples — Loki (logs) and Tempo (traces)

Companion to `ADDING-ALERTS.md`. Datasource UIDs in provisioned Grafana alert
rules: `prometheus` (default), `loki`, `tempo`. All samples below were validated
against the live cluster on 2026-12-21.

## Two ways to alert on logs/traces

| Approach | Datasource UID | Best for | Notes |
|---|---|---|---|
| PromQL over metrics | `prometheus` | rates, error ratios, p99 latency | Tempo's metrics-generator already remote-writes span metrics into Prometheus (`traces_spanmetrics_*`), so **most trace-based alerts should just use Prometheus** — simplest and cheapest |
| LogQL / TraceQL metrics query directly in the rule | `loki` / `tempo` | one-off checks against raw logs/spans | Grafana supports LogQL/TraceQL as the rule's query model; use when no pre-aggregated metric exists |

## Important cluster facts (2026-12-21)

- **No log shipper is deployed** (no promtail/alloy/grafana-agent), so Loki
  currently holds **zero log streams** — LogQL samples return empty. Deploy a
  shipper (e.g. grafana/alloy DaemonSet) first if you want log-based alerts;
  the LogQL syntax below is validated for correctness against Loki's API.
- Tempo is ingesting traces for `service=shelfie-api` (spans `GET /health`,
  `http.response.status_code=200`) and its metrics generator exports
  `traces_spanmetrics_*` to Prometheus (verified: `calls_total ≈ 0.18 spans/s`,
  p99 latency computable from `traces_spanmetrics_latency_bucket`).
- Tempo search API: `GET /api/search?q={...}&start=..&end=..` works, but
  currently **0 error spans** (`{status=error}` empty) — error alert would stay
  silent, as expected for a healthy app.

## Loki samples (datasourceUid: loki)

Rule `model` for a Loki rule looks like a Prometheus one but with a LogQL
metric query:

```yaml
- uid: myapp-loki-error-spike
  title: MyApp error log spike
  condition: A
  data:
    - refId: A
      relativeTimeRange: { from: 600, to: 0 }
      datasourceUid: loki                    # <-- loki, not prometheus
      model:
        expr: sum by (namespace) (sum_over_time({namespace="myapp"} |= "error" [10m]))
        instant: false                      # LogQL metric queries are range queries; use instant:false
        refId: A
  noDataState: OK                         # empty result (no errors) = healthy; NEVER use NoData here (see ADDING-ALERTS.md gotcha #1)
  execErrState: Alerting
  for: 10m
  annotations:
    summary: 'namespace {{ $labels.namespace }} logged {{ $values.A }} error lines in 10m'
  labels:
    severity: warning
```

Other useful LogQL shapes (put inside `expr`, keep `instant: false`):

```logql
# error ratio per pod
sum by (pod) (sum_over_time({namespace="myapp"} |~ "error|exception|fatal" [10m]))
  / sum by (pod) (count_over_time({namespace="myapp"} [10m]))

# JSON logs: filter on a parsed field
sum(count_over_time({namespace="myapp"} | json | status_code=~"5.." [10m]))

# panic stack traces
sum(count_over_time({namespace="myapp"} |= "panic:" [10m]))
```

Validate any LogQL in Grafana → Explore (Loki) or directly:
`curl -G localhost:3100/loki/api/v1/query_range --data-urlencode 'query=...'`
(port-forward `svc/monitoring-loki`).

## Tempo samples

### A) Via Prometheus span-metrics (datasourceUid: prometheus) — recommended

```yaml
- uid: myapp-tempo-error-rate
  title: MyApp 5xx span rate elevated
  condition: A
  data:
    - refId: A
      relativeTimeRange: { from: 300, to: 0 }
      datasourceUid: prometheus
      model:
        # status_code label is OTel-style (STATUS_CODE_ERROR); http 5xx spans carry http.response.status_code="5xx" in spanmetrics only if mapped — filter on either:
        expr: sum by (service) (rate(traces_spanmetrics_calls_total{status_code="STATUS_CODE_ERROR"}[5m])) > 0.05
        instant: true
        refId: A
  noDataState: OK
  execErrState: Alerting
  for: 10m
  annotations:
    summary: 'service {{ $labels.service }} error span rate {{ $values.A }}/s'
  labels:
    severity: critical
- uid: myapp-tempo-p99-latency
  title: MyApp p99 latency high
  condition: A
  data:
    - refId: A
      relativeTimeRange: { from: 900, to: 0 }
      datasourceUid: prometheus
      model:
        expr: histogram_quantile(0.99, sum by (le, service) (rate(traces_spanmetrics_latency_bucket{service=~"myapp.*"}[15m]))) > 1
        instant: true
        refId: A
  noDataState: OK
  execErrState: Alerting
  for: 15m
  annotations:
    summary: 'p99 latency of {{ $labels.service }} is {{ $values.A }}s (> 1s)'
  labels:
    severity: warning
```

Verified working on this cluster:
`histogram_quantile(0.99, sum by (le) (rate(traces_spanmetrics_latency_bucket[5m])))` → ≈7 ms p99 for shelfie-api.

### B) Direct TraceQL metrics in the rule (datasourceUid: tempo)

Use when you need span-attribute filtering the generator didn't aggregate.
Note: this Tempo's `/api/metrics/*` endpoint expects **TraceQL metrics**
(e.g. `sum(rate({http.response.status_code=~"5.."}[5m]))` — the bare `rate(...)`
form seen in some docs is rejected by this version; wrap the span selector in
`{...}`):

```yaml
- uid: myapp-traceql-slow
  title: MyApp slow traces
  condition: A
  data:
    - refId: A
      relativeTimeRange: { from: 600, to: 0 }
      datasourceUid: tempo
      model:
        expr: sum(rate({service.name="myapp" && duration > 1s}[10m]))
        instant: false
        refId: A
  noDataState: OK
  execErrState: Alerting
  for: 10m
  annotations:
    summary: '{{ $values.A }} slow (>1s) traces/s for myapp'
  labels:
    severity: warning
```

Spot-check TraceQL search against the API:
`curl -G localhost:3200/api/search --data-urlencode 'q={status=error}' --data-urlencode "start=$(($(date +%s)-3600))" --data-urlencode "end=$(date +%s)"`.

## Reminders

- Always `noDataState: OK` (Grafana 13.x fires phantom `DatasourceNoData`
  otherwise — see `ADDING-ALERTS.md`).
- Unique `uid` cluster-wide; prefix with your app (`myapp-...`).
- Provisioned rules are read-only in the UI; iterate via git + ArgoCD.
- Delivery: root policy → Discord, grouped by `grafana_folder,alertname`.
