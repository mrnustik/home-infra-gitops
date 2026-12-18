# TODO: Provision Grafana alerting config via GitOps (alerts sidecar)

## Background

On 2026-12-18 Grafana lost all alert rules and the Discord contact point. Root
cause: `/var/lib/grafana` (SQLite `grafana.db`) was an `emptyDir`, so the pod
reschedule onto `bislipur` booted a fresh empty DB. Fixed by enabling
`grafana.persistence` (5Gi Longhorn PVC `monitoring-grafana`, commit `f421a3f`),
which protects DB-stored alerting config from pod restarts.

Remaining gap: if the PVC/DB is ever lost again (or the cluster is rebuilt),
all alerting config must be re-created by hand in the UI. The chart's
datasource/dashboard sidecars already make datasources and dashboards survive
this (29 dashboards were re-injected after the data loss); alerting config
should get the same treatment.

## What to do

Enable the kube-prometheus-stack grafana subchart **alerts sidecar**
(`grafana-15.0.0`, `sidecar.alerts`) in `monitoring/values.yaml`:

```yaml
kube-prometheus-stack:
  grafana:
    sidecar:
      alerts:
        enabled: true
        searchNamespace: monitoring   # or ALL
```

The sidecar (kiwigrid/k8s-sidecar) watches the K8s API for ConfigMaps/Secrets
labeled `grafana_alert: "1"` and copies them into
`/etc/grafana/provisioning/alerting/`, where Grafana provisions them as
read-only:

- `contact-points.yaml` — e.g. the Discord receiver (webhook URL)
- provisioning `policies` — notification policy (currently default receiver
  `empty`, lost on 2026-12-18)
- alert rules can also be provisioned as YAML (`apiVersion: 1`, `groups:` with
  rules), migrating current UI-created rules into git

## Credential handling

The Discord webhook URL is a secret — do NOT commit it to git. Options:

1. Store the webhook in an existing untracked K8s Secret
   (e.g. extend `monitoring/monitoring-grafana`-style handling: create
   `grafana-discord-webhook` secret out-of-band) and reference the URL in the
   provisioned contact-point Secret via `envValueFrom` templating, or
2. Create the labeled `grafana_alert` Secret out-of-band with
   `kubectl create secret generic ... --from-literal=contact-points.yaml=...`
   and keep only a redacted template (`<redacted>`) in git as documentation.

Per repo policy (AGENTS.md): never commit credentials/tokens — use `<redacted>`.

## Deployment notes

- The alerting config Secret/ConfigMap must be ArgoCD-managed or at least
  labeled `grafana_alert: "1"` in namespace `monitoring`. Since ArgoCD prunes
  untracked resources on the `monitoring` app, prefer either:
  - a separate ArgoCD Application (like `monitors-*`) targeting the
    `monitoring` namespace for the alerting Secret, or
  - `argocd.argoproj.io/sync-options: Prune=false` annotations if kept
    untracked.
- Validate with `helm template --kube-version v1.37.2` (sidecar container
  `grafana-sc-alerts` appears, `FOLDER=/etc/grafana/provisioning/alerting`).
- After rollout, verify via API: `GET /api/v1/provisioning/contact-points`
  shows the Discord receiver as `provisioned: true`. Restart/delete the Grafana
  pod and confirm config persists (PVC) and is re-provisioned (sidecar).
- Provisioned objects are read-only in the Grafana UI — all future changes go
  through git.

## Done criteria

- [ ] `sidecar.alerts.enabled: true` in `monitoring/values.yaml`, committed+pushed
- [ ] Labeled alerting Secret(s) in git (redacted) or separate ArgoCD app applied
- [ ] Discord contact point + notification policy visible via provisioning API
- [ ] Pod restart test: config survives and is marked provisioned
- [ ] CHANGELOG.md entry under the change date
