# Adding dashboards for your own app (guide for other agents / app repos)

TL;DR: **drop a ConfigMap labeled `grafana_dashboard: "1"` containing your
dashboard JSON into your app's ArgoCD Application path, in your app's
namespace.** The `grafana-sc-dashboard` sidecar in the Grafana pod watches **all
namespaces** and imports it automatically into Grafana. No Grafana UI work, no
extra permissions, nothing else to configure.

## How it works

```
your app repo (GitOps)
  <path-to-your-app>/dashboard.yaml         # ConfigMap, label grafana_dashboard: "1"
        │  your existing ArgoCD Application (dest = your namespace)
        ▼
K8s: ConfigMap in YOUR namespace, label grafana_dashboard: "1"
        │  grafana-sc-dashboard sidecar (NAMESPACE=ALL, RESOURCE=both, UNIQUE_FILENAMES=true)
        ▼
/tmp/dashboards/<folder>/...  →  Grafana file provider (sidecarProvider) imports the JSON
        ▼
Grafana UI — folder "General", or your own folder if you set the annotation below
```

Sidecar config: kube-prometheus-stack defaults in `monitoring/values.yaml`
(`sidecar.dashboards` runs with `searchNamespace: ALL`, label
`grafana_dashboard="1"`); we additionally set `folderAnnotation: grafana_folder`
and `dashboards.provider.foldersFromFilesStructure: true` so each app can have
its own Grafana folder.

## Minimal example (copy-paste into your app's GitOps path)

```yaml
apiVersion: v1
kind: ConfigMap
metadata:
  name: myapp-dashboard
  namespace: myapp                 # your app's namespace — same as your Application's destination
  labels:
    grafana_dashboard: "1"           # THE label that makes the sidecar import it
  annotations:
    grafana_folder: MyApp           # optional: dashboard lands in the "MyApp" Grafana folder
                                     # instead of "General"
data:
  myapp.json: |                      # any *.json key; the value is the dashboard JSON
    {
      "title": "MyApp overview",
      "uid": "myapp-overview",        # give it a stable, unique uid (cluster-wide)
      "schemaVersion": 39,
      "version": 1,
      "timezone": "browser",
      "panels": [
        {
          "id": 1,
          "title": "Request rate",
          "type": "timeseries",
          "datasource": { "type": "prometheus", "uid": "prometheus" },
          "targets": [{ "expr": "sum(rate(http_requests_total{namespace=\"myapp\"}[5m]))", "refId": "A" }],
          "gridPos": { "h": 8, "w": 12, "x": 0, "y": 0 }
        }
      ]
    }
```

Get a ready-made JSON: build the dashboard in Grafana UI (admin creds in secret
`monitoring-grafana`), then **Share → Export → Save to file**, and paste the
JSON into the ConfigMap. Set `"uid"` yourself — it must be unique across the
cluster. Use datasource uid `prometheus` (also available: `loki`, `tempo`).

## Gotchas

1. **Label exactly `grafana_dashboard: "1"`** (sidecar matches label *and*
   value). ConfigMaps and Secrets both work (`RESOURCE=both`); dashboards are
   not sensitive, so a ConfigMap is the norm.
2. **Key name must end in `.json`** — that's what the sidecar treats as a
   dashboard file.
3. **`UNIQUE_FILENAMES=true`**: the sidecar prefixes files with
   `<namespace>_<resource>_<key>`, so two apps both using key `dashboard.json`
   never overwrite each other.
4. **`grafana_folder` annotation is optional.** Without it the dashboard goes
   to "General". With it, the dashboard goes to a folder of that name
   (requires `foldersFromFilesStructure: true`, which we set). Folder names are
   per-annotation-value, so use your app name.
5. **Dashboard `uid` must be unique cluster-wide.** If two ConfigMaps define the
   same uid, the last one imported wins (silently). Prefix with your app:
   `myapp-overview`.
6. **Provisioned dashboards via the file provider are editable in the UI but
   drift on reload** — treat git as the source of truth; the sidecar re-imports
   on change (and on Grafana restart) because dashboards are **not** DB-persisted
   for provider-loaded content. Changes via UI may be overwritten — that's
   intended.
7. **Validate before committing**: after pushing, watch
   `kubectl -n monitoring logs deploy/monitoring-grafana -c grafana-sc-dashboard --tail=20`
   for `Writing /tmp/dashboards/...`; the dashboard appears in the UI within
   `updateIntervalSeconds: 30`. Or query the API:
   `GET /api/search?type=dash-db&query=MyApp`.
8. **Datasources**: reference them by uid — `prometheus`, `loki`, `tempo` —
   not by name.

## Reference files

- `monitoring/values.yaml` — `sidecar.dashboards` (folderAnnotation +
  foldersFromFilesStructure), `sidecar.alerts` (the alerting equivalent)
- `monitoring/alerts/ADDING-ALERTS.md` — same pattern for alert rules
- `monitoring/alerts/README.md` — full runbook incl. credentials
