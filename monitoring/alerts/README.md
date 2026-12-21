# Grafana alerting via GitOps (alerts sidecar)

Goal (from TODOS.md): Grafana alerting config survives DB/PVC loss and cluster
rebuilds because it is provisioned from Kubernetes resources that ArgoCD
manages — instead of being created by hand in the UI and stored only in the
SQLite DB.

## How it works

1. `monitoring/values.yaml` enables the kube-prometheus-stack grafana
   **alerts sidecar** (`sidecar.alerts.enabled: true`) with
   `searchNamespace: ALL`. The kiwigrid/k8s-sidecar container
   (`grafana-sc-alerts`) watches ConfigMaps **and** Secrets labeled
   `grafana_alert: "1"` in **all namespaces** and copies their keys into
   `/etc/grafana/provisioning/alerting/`. Grafana provisions those files
   read-only and reloads on change (the sidecar calls
   `/api/admin/provisioning/alerting/reload`).
   - ClusterRole `monitoring-grafana-clusterrole` is extended automatically by
     the chart (`get/watch/list` on `configmaps,secrets` cluster-wide), so
     the `ALL` namespace search needs no extra RBAC.
2. Because `searchNamespace: ALL`, **every app can create its own alerting
   resources in its own namespace**: label any ConfigMap/Secret with
   `grafana_alert: "1"` and it is picked up. See
   `monitors/shelfie/alerting-example.yaml` (deployed by the `monitors-shelfie`
   ArgoCD app into namespace `shelfie`) for a working example: an app-owned
   alert rule folder + a PrometheusRule. App rules flow through the root
   notification policy below and land in Discord.
3. Base config deployed in namespace `monitoring`:
   - `monitors/alerting/grafana-notification-policies.yaml` — deployed by the
     `monitors-alerting` ArgoCD app (see
     `argocd/monitors-alerting-application.yaml`) as ConfigMap
     `grafana-notification-policies` (label `grafana_alert: "1"`), setting the
     **root policy** to receiver `discord`, so alerts from all namespaces are
     delivered without per-app routing setup.
   - Contact point — **Secret** `grafana-contact-points` in `monitoring`
     (created out-of-band; the webhook URL is a credential, so a Secret, not a
     ConfigMap). Redacted template kept in git at `contact-points.yaml` in
     this directory with `url: ${DISCORD_WEBHOOK_URL}`. `DISCORD_WEBHOOK_URL` is
     injected into the Grafana pod from Secret `grafana-discord-webhook` via
     `grafana.envValueFrom` in `monitoring/values.yaml`; Grafana expands
     `${DISCORD_WEBHOOK_URL}` in provisioning files at load time.

## Credential handling (repo policy: never commit secrets)

The Discord webhook URL is **not** in git. Create it out-of-band once (it is
untracked by ArgoCD, so prune can't remove it — same pattern as the
`monitoring-grafana` admin secret):

```sh
kubectl --context k3s-ansible -n monitoring create secret generic grafana-discord-webhook \
  --from-literal=webhook-url='https://discordapp.com/api/webhooks/<id>/<token>'
```

Then the deployed Secret with the labeled contact point (also created
out-of-band, template in `contact-points.yaml` with the env reference —
apply it as-is; no secret value is in any manifest):

```sh
kubectl --context k3s-ansible -n monitoring apply -f - <<'EOF'
apiVersion: v1
kind: Secret
metadata:
  name: grafana-contact-points
  namespace: monitoring
  labels:
    grafana_alert: "1"
type: Opaque
stringData:
  contact-points.yaml: |
    apiVersion: 1
    contactPoints:
      - orgId: 1
        name: discord
        receivers:
          - uid: discord
            type: discord
            settings:
              url: ${DISCORD_WEBHOOK_URL}
            disableResolveMessage: false
EOF
```

The two out-of-band resources above are deliberately NOT managed by any ArgoCD
app; the `monitoring` app has `prune: true` but only prunes resources it
previously tracked, and these were never tracked (same pattern as the
`monitoring-grafana` admin secret). The labeled ConfigMap
`grafana-notification-policies` IS tracked — deployed by the `monitors-alerting`
ArgoCD app from `monitors/alerting/grafana-notification-policies.yaml`.

## Enabling app-owned alerts (any namespace)

Drop a ConfigMap or Secret labeled `grafana_alert: "1"` into your app's
GitOps path (any namespace) containing e.g. `rule.yaml`:

```yaml
apiVersion: v1
kind: ConfigMap
metadata:
  name: myapp-alert-rules
  namespace: myapp
  labels:
    grafana_alert: "1"
data:
  rule.yaml: |
    apiVersion: 1
    groups:
      - orgId: 1
        name: myapp
        folder: MyApp
        interval: 60s
        rules:
          - uid: myapp-high-error-rate
            title: MyApp high error rate
            condition: A
            data:
              - refId: A
                relativeTimeRange: { from: 300, to: 0 }
                datasourceUid: prometheus
                model:
                  expr: sum(rate(http_requests_total{status=~"5.."}[5m])) > 0.1
                  instant: true
            noDataState: NoData
            execErrState: Error
```

plus a Prometheus-operator `PrometheusRule` (ruleSelector picks up all rules
because of `ruleSelectorNilUsesHelmValues: false`). See
`monitors/shelfie/alerting-example.yaml` for the full pattern.

## Verifying

```sh
# sidecar container present with ALL namespaces + alerting folder
kubectl -n monitoring get deploy monitoring-grafana -o jsonpath='{.spec.template.spec.containers[*].name}'
kubectl -n monitoring get deploy monitoring-grafana -o jsonpath='{range .spec.template.spec.containers[?(@.name=="grafana-sc-alerts")].env[*]}{.name}={.value}{"\n"}{end}'

# provisioned config visible via API (admin creds from secret monitoring-grafana)
GF_POD=$(kubectl -n monitoring get pod -l app.kubernetes.io/name=grafana -o name)
kubectl -n monitoring exec $GF_POD -c grafana -- \
  curl -s -u admin:$(kubectl -n monitoring get secret monitoring-grafana -o jsonpath='{.data.admin-password}' | base64 -d) \
  http://localhost:3000/api/v1/provisioning/contact-points | jq
kubectl -n monitoring exec $GF_POD -c grafana -- \
  curl -s -u admin:... http://localhost:3000/api/v1/provisioning/policies | jq
```

Restart test: `kubectl -n monitoring delete pod -l app.kubernetes.io/name=grafana` —
after the pod is back, the contact point still shows `provisioned: true` (from
the sidecar) and persists across further restarts (PVC `monitoring-grafana`).
