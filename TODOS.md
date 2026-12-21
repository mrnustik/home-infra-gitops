# TODOS

## Alerting

- [x] Provision Grafana contact points/notification policies via the chart's alerts sidecar (GitOps-managed, survives DB loss) — details: `tasks/grafana-alerting-sidecar-gitops.md`. Done 2026-12-21: `sidecar.alerts` enabled with `searchNamespace: ALL` (apps in any namespace can ship `grafana_alert: "1"` resources), root notification policy via ArgoCD app `monitors-alerting`, Discord contact point via out-of-band Secret `grafana-contact-points` with `${DISCORD_WEBHOOK_URL}` expanded from the Grafana pod env (`grafana-discord-webhook` secret, never in git). Runbook: `monitoring/alerts/README.md`.
