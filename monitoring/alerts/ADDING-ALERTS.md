# Adding alerts for your own app (guide for other agents / app repos)

TL;DR: **drop a ConfigMap (or Secret) labeled `grafana_alert: "1"` into your app's
ArgoCD Application path, in your app's namespace.** Grafana's alerts sidecar
watches *all* namespaces, copies the file into its provisioning folder, and the
root notification policy sends every alert to Discord automatically. No contact
point, no policy, no extra setup needed on your side.

## How it works

```
your app repo (GitOps)
  <path-to-your-app>/alert-rules.yaml        # ConfigMap, label grafana_alert: "1"
        │  ArgoCD Application (your existing app, dest = your namespace)
        ▼
K8s: ConfigMap in YOUR namespace, label grafana_alert: "1"
        │  grafana-sc-alerts sidecar (searchNamespace: ALL) — watches ConfigMaps AND Secrets
        ▼
/etc/grafana/provisioning/alerting/  →  Grafana provisions it read-only (folder "Alerts"/your folder)
        │  root notification policy (receiver: discord)
        ▼
Discord channel
```

- Sidecar config lives in `monitoring/values.yaml` (`grafana.sidecar.alerts`,
  `searchNamespace: ALL`, `enableUniqueFilenames: true` — file names get prefixed
  with namespace+resource, so identical keys like `rule.yaml` from different
  namespaces never collide).
- Base config (contact point, root policy, cluster-wide rules) is managed in
  `monitors/alerting/` — see `README.md` there for the full runbook.

## Minimal example (copy-paste into your app's GitOps path)

```yaml
apiVersion: v1
kind: ConfigMap
metadata:
  name: myapp-alert-rules          # any name
  namespace: myapp                  # your app's namespace — same as your Application's destination
  labels:
    grafana_alert: "1"              # THE label that makes the sidecar pick it up
data:
  rule.yaml: |                     # any *.yaml key; becomes the provisioning file
    apiVersion: 1
    groups:
      - orgId: 1
        name: myapp                 # group name (shows in Grafana/Discord grouping)
        folder: MyApp              # Grafana folder; create per-app folders to keep things tidy
        interval: 60s              # evaluation interval
        rules:
          - uid: myapp-down        # must be unique cluster-wide
            title: MyApp is down
            condition: A
            data:
              - refId: A
                relativeTimeRange: { from: 300, to: 0 }
                datasourceUid: prometheus
                model:
                  expr: up{namespace="myapp"} == 0
                  instant: true
                  refId: A
            noDataState: OK            # see "Gotchas" below — do NOT use NoData
            execErrState: Alerting
            for: 5m                    # how long the condition must hold before firing
            annotations:
              summary: No myapp pods are up — check deployment/ingress.
            labels:
              severity: critical     # rendered in the Discord message; informational only
```

Point the `expr` at `datasourceUid: prometheus`. Available datasources:
`prometheus` (default), `loki`, `tempo`.

## Adding a PrometheusRule too (optional but recommended)

Grafana-provisioned rules evaluate in Grafana; Prometheus-side `PrometheusRule`
objects are also picked up (Prometheus is configured with
`ruleSelectorNilUsesHelmValues: false`, i.e. all rules in all namespaces).
Use a PrometheusRule when you want Alertmanager-style recording/evaluation,
and a Grafana group when you want the alert delivered via the Discord contact
point. For a working pair, see `monitors/shelfie/alerting-example.yaml`.

## Gotchas (learned the hard way — read this)

1. **`noDataState: OK`, never `NoData`.** On our Grafana (13.x), provisioned
   rules with `noDataState: NoData` still fire a synthetic `DatasourceNoData`
   alert whenever the query returns zero series. Most "is X down" queries
   (`up == 0`, `phase == "Pending"`) return empty when healthy, so they all
   used `noDataState: OK`. Verified live 2026-12-21.
2. **Empty query result = alert stays silent with `noDataState: OK`** — which
   also means a typo'd metric name silently never fires. Validate your expr in
   Grafana → Explore (Prometheus) before committing, and expect at least one
   evaluation interval (≤60s + `for:`) before state changes.
3. **`uid` must be unique across the whole cluster** (all namespaces share the
   provisioning folder). Prefix it with your app name (e.g. `shelfie-down`).
4. **Provisioned rules are read-only in the Grafana UI.** All changes go
   through git + ArgoCD; after pushing, the sidecar reloads within seconds
   (watch `kubectl -n monitoring logs deploy/monitoring-grafana -c grafana-sc-alerts`).
5. **Secrets**: if a rule's expression needs a secret, do NOT put the secret in
   the ConfigMap. Reference an env var of the Grafana pod instead — pattern in
   `monitoring/alerts/contact-points.yaml` + `monitoring/alerts/README.md`
   (env is injected via `grafana.envValueFrom` from an out-of-band Secret).
   Never commit credentials (repo policy).
6. **YAML gotcha in annotations**: unquoted text containing `<`, `>`, `%` or
   `{{ ... }}` breaks parsing of the *provisioning file* — single-quote such
   strings (see `monitors/alerting/grafana-alert-rules-cluster.yaml` for
   examples).
7. **Testing**: `kubectl -n monitoring get cm <your-cm> -o yaml` to confirm the
   label, then check the provisioning API:
   `curl -u admin:<pw> localhost:3000/api/v1/provisioning/alert-rules` (port-forward
   the grafana svc). Your rules show `provenance: file`.

## Severity → delivery

All severities go to the single Discord channel; the root policy groups by
`grafana_folder, alertname` (`group_wait 30s`, `repeat_interval 4h`). Use the
`severity` label (`critical`/`warning`) for filtering/readability in Discord.

## Reference files in this repo

- `monitors/alerting/grafana-alert-rules-cluster.yaml` — 28 cluster rules, good syntax reference
- `monitors/alerting/grafana-notification-policies.yaml` — root policy (Discord receiver)
- `monitors/shelfie/alerting-example.yaml` — minimal app-owned example
- `argocd/monitors-alerting-application.yaml` — the ArgoCD app that deploys `monitors/alerting/`
- `monitoring/alerts/README.md` — full alerting runbook (sidecar, credentials, verification)
- `monitoring/alerts/ALERT-QUERIES-LOKI-TEMPO.md` — LogQL/TraceQL alert samples (datasources `loki`/`tempo`, plus Prometheus span-metrics)
- `monitoring/alerts/ADDING-DASHBOARDS.md` — the dashboard equivalent: any ConfigMap labeled `grafana_dashboard: "1"` in your namespace becomes a Grafana dashboard (per-app folder via the `grafana_folder` annotation)
