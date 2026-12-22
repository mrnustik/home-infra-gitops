# Cluster Changelog

Changelog for all changes made to the k3s cluster by the assistant (context `k3s-ansible`, node `bolofar`).

## Changelog policy

- **Every change the assistant makes to the cluster must be recorded here**, no exceptions — whether applied directly with `kubectl`, via an ArgoCD `Application` (e.g. files in `argocd/`), via Ansible (`ansible-playbooks/`), or any other tool.
- Record the entry **in the same session as the change**, before moving on to anything else.
- One bullet per change, under the matching category, newest entries at the top of each category.
- Entry format: `- <what changed> (<how it was applied>: <command/manifest/namespace/resource>) — <why/result>`.
- Entries are grouped by date (`## YYYY-MM-DD`). Use the current date when adding an entry; create the section if it doesn't exist yet, keeping sections in descending date order.
- If a change is reverted, add a new `### Reverted` entry referencing the original — never delete history.
- Read-only commands (`kubectl get`, `describe`, `logs`, ...) are not changes and do not need entries.

## 2026-12-22

### Removed

- **Deleted empty leftover namespace `argotest`** (kubectl delete namespace argotest) — contained no resources, unused since cluster creation 59d ago.

## 2026-12-21

### Added

- **Grafana Alloy deployed and verified in `monitoring` as the single OTLP entry point** (alloy subchart 1.17.0 in umbrella `monitoring` chart, DaemonSet, Service `alloy` = `alloy.monitoring.svc.cluster.local:4317/:4318`, ArgoCD `monitoring` app Synced/Healthy, all 4 pods Running). Config validated against official Alloy docs: `otelcol.receiver.otlp` (grpc+http) → traces `otelcol.exporter.otlp` → `monitoring-tempo:4317`; logs `otelcol.exporter.otlphttp` with `logs_endpoint=http://monitoring-loki.monitoring.svc.cluster.local:3100/otlp/v1/logs`; metrics `otelcol.processor.batch` → `otelcol.exporter.prometheus` (`resource_to_telemetry_conversion=true`) → `prometheus.remote_write` → Prometheus `/api/v1/write`. E2E from namespace `default` to `alloy.monitoring.svc.cluster.local:4318`: log landed in Loki as `{service_name="alloy-e2e-test"}` (`service.name` resource attr → label), metric `alloy_e2e_metric{service_name="alloy-e2e-test"}` in Prometheus, span in Tempo — all HTTP 200. Existing direct ingestion untouched. Apps can be repointed to `http://alloy.monitoring.svc.cluster.local:4317`.
- **Grafana alerting is now GitOps-provisioned via the chart's alerts sidecar** (closes the TODOS.md alerting item): in `monitoring/values.yaml` enabled `kube-prometheus-stack.grafana.sidecar.alerts` (`enabled: true`, `searchNamespace: ALL`, `enableUniqueFilenames: true` on the sidecar level) plus `grafana.envValueFrom.DISCORD_WEBHOOK_URL` from out-of-band Secret `grafana-discord-webhook` — pushed to main, ArgoCD `monitoring` app self-heals, so the pod gains container `grafana-sc-alerts` (FOLDER=/etc/grafana/provisioning/alerting, LABEL=grafana_alert, RESOURCE=both, NAMESPACE=ALL) and the chart ClusterRole gets cluster-wide get/watch/list on configmaps+secrets. Validated with `helm template --kube-version v1.37.2`. Effect: any ConfigMap/Secret labeled `grafana_alert: "1"` in ANY namespace is provisioned into Grafana read-only, so apps can ship their own alert rules/contact points in their own namespace (example: `monitors/shelfie/alerting-example.yaml`). Why: after the 2026-12-18 emptyDir DB loss, alerting config must survive DB/PVC loss and cluster rebuilds from git, like datasources/dashboards.
- **Root notification policy + Discord contact point now provisioned**: new ArgoCD `Application` `monitors-alerting` (`argocd/monitors-alerting-application.yaml`, path `monitors/alerting`, dest namespace `monitoring`, automated prune/selfHeal) deploying labeled ConfigMap `grafana-notification-policies` (root policy → receiver `discord`, group_by grafana_folder+alertname, 30s/5m/4h). The Discord contact point is created OUT-OF-BAND as labeled Secret `grafana-contact-points` (webhook URL referenced as `${DISCORD_WEBHOOK_URL}`, expanded by Grafana from the Grafana pod env injected from Secret `grafana-discord-webhook`; webhook itself created via `kubectl create secret generic ... --from-literal=webhook-url=<redacted>`) — no credential in git per AGENTS.md. Redacted template + full runbook committed at `monitoring/alerts/` (`contact-points.yaml`, `README.md`).

### Changed

- **Created the out-of-band alerting credentials, registered the `monitors-alerting` app, and verified end-to-end (incl. pod restart)**: `kubectl create secret generic grafana-discord-webhook -n monitoring --from-literal=webhook-url=<redacted>` (Discord webhook, never committed) and labeled Secret `grafana-contact-points` (key `contact-points.yaml` with `url: ${DISCORD_WEBHOOK_URL}`) via `kubectl apply -n monitoring`; `kubectl apply -f argocd/monitors-alerting-application.yaml` (app now Synced/Healthy; deploys labeled ConfigMap `grafana-notification-policies`). Both secrets are untracked by ArgoCD, so the `monitoring` app's prune does not remove them. Grafana rolled to pod `monitoring-grafana-66f9774466-*` 4/4 Running with `grafana-sc-alerts` (NAMESPACE=ALL, FOLDER=/etc/grafana/provisioning/alerting, UNIQUE_FILENAMES=true); sidecar logs show it wrote the contact point, the root policy, AND the app-owned `namespace_shelfie.configmap_shelfie-alert-rules.rule.yaml`. Provisioning API shows all `provenance: file`: contact point `discord` (url set from env), root policy receiver `discord`, alert rule `shelfie-no-requests` in folder `Shelfie`. Restart test: deleted the Grafana pod — the recreated pod re-provisioned everything from the labeled resources and the Longhorn PVC `monitoring-grafana` retains DB state. All ArgoCD apps Synced/Healthy.

### Fixed

- **Phantom `DatasourceNoData` alerts firing to Discord (19 of them) after the alert-rule rollout**: provisioned rules with `noDataState: NoData` on Grafana 13.4 still emit a synthetic `DatasourceNoData` alert when the query returns zero series (verified live with a scratch rule via the provisioning API: `NoData` kept firing, `OK` went quiet). Since almost all 28 cluster rules legitimately return empty when healthy (e.g. `up{job="x"} == 0`), all 28 were switched from `noDataState: NoData` to `noDataState: OK` in `monitors/alerting/grafana-alert-rules-cluster.yaml` (committed+pushed, `monitors-alerting` self-healed, sidecar re-provisioned) — confirmed resolved: no more `DatasourceNoData` in Alertmanager, rule states back to inactive/pending. Scratch test rule deleted. Root note added to the rule file header.

### Added

- **28 cluster alert rules (Tier 1 criticals + Tier 2 capacity) provisioned into Grafana via GitOps**: new manifest `monitors/alerting/grafana-alert-rules-cluster.yaml` (labeled ConfigMap `grafana-alert-rules`, collected by the `grafana-sc-alerts` sidecar into `/etc/grafana/provisioning/alerting/`, folder `Cluster`), deployed by the existing `monitors-alerting` ArgoCD app — committed and pushed to main. **Documentation for other agents adding app alerts committed** at `monitoring/alerts/ADDING-ALERTS.md`: how to ship alert rules from any app's own ArgoCD Application (labeled `grafana_alert: "1"` ConfigMap in the app's namespace, picked up cluster-wide by the `searchNamespace: ALL` sidecar and routed to Discord by the root policy), plus the hard-learned gotchas (noDataState must be `OK` on Grafana 13.x, unique rule uids, read-only provisioning, quote `<`/`>`/`%` in annotations, no credentials in git). Also committed `monitoring/alerts/ALERT-QUERIES-LOKI-TEMPO.md`: validated LogQL/TraceQL alert samples for app agents — Loki rules (datasourceUid `loki`, LogQL metric exprs, `instant: false`), Tempo via Prometheus span-metrics (`traces_spanmetrics_*`, recommended) and direct TraceQL (datasourceUid `tempo`, note this Tempo rejects bare `rate(...)`, needs `{...}` selectors); documents current cluster facts (no log shipper deployed so Loki is empty; Tempo ingesting shelfie-api spans; 0 error spans). **Verified dashboards end-to-end**: after pushing `91c2798`, the Grafana pod rolled (had to delete the old pod once — new pod was blocked on RWO PVC attach while the old one still ran), `grafana-sc-dashboard` now has `FOLDER_ANNOTATION=grafana_folder`, the `monitoring-grafana-config-dashboards` provider ConfigMap renders `foldersFromFilesStructure: true`, and `GET /api/search?type=dash-db` shows all 29 existing dashboards imported (General folder). Apps can now register dashboards from their own namespaces via `grafana_dashboard: "1"` ConfigMaps. Also committed `monitoring/alerts/ADDING-DASHBOARDS.md` (app-side dashboard guide) and enabled per-app Grafana folders in `monitoring/values.yaml`: `sidecar.dashboards.folderAnnotation: grafana_folder` + `sidecar.dashboards.provider.foldersFromFilesStructure: true` (the dashboards sidecar already ran with `searchNamespace: ALL`, label `grafana_dashboard="1"`, so apps can already ship dashboards from their own namespaces — validated with `helm template`: sidecar gets FOLDER_ANNOTATION=grafana_folder, provider renders foldersFromFilesStructure: true). Note: the provider key must live under sidecar.dashboards — a duplicate top-level dashboards: key silently shadows (caught via helm template). Groups: `cluster-nodes` (NodeNotReady/Memory/Disk/PIDPressure, node-exporter+kubelet+kube-apiserver down, apiserver 5xx), `cluster-pods-storage` (Pending pods, CrashLoop>3/h, image-pull errors, PVC Pending/Lost, Longhorn volume degraded/faulted), `cluster-controlplane-apps` (monitoring components down, ArgoCD app OutOfSync/Degraded, Prometheus rule-eval failures), `cluster-capacity` (node root-disk <15%/<5%, Longhorn per-node storage <15% free, PVC >80%/>90%, node memory <15%/<8%, Prometheus TSDB >5GiB of the 6GB cap, restarts>5/h). All 28 PromQL expressions were validated live against Prometheus (`/api/v1/query` all return success; 27 currently return 0 series = healthy, Longhorn disk usage alert would fire only below 15% — current free space 68-74%). Severities: 16 critical / 12 warning, all routed to the Discord contact point by the provisioned root policy. Note: one expression initially used `(scheduled+reservation)/capacity` which misfired on boindil (8.5% allocatable by reservation despite 73% actual free) — corrected to actual `storage_usage_bytes/capacity`.

## 2026-12-18

### Fixed

- **Root-caused the lost Grafana alert rules / Discord contact point: Grafana had no persistent storage.** The `storage` volume mounted at `/var/lib/grafana` (SQLite `grafana.db` — alert rules, contact points, notification policies) was an `emptyDir`, so any pod restart/reschedule booted a fresh empty DB. Verified live via the provisioning API (`alert-rules` and `contact-points` both `[]`) after the pod `monitoring-grafana-5fff8c4bc6-7g9bt` was recreated ~20h earlier when the descheduler rebalanced pods off `bolofar` onto the new agent `bislipur`. Fix: added `grafana.persistence` (enabled, `storageClassName: longhorn`, 5Gi) to `monitoring/values.yaml` (commit `f421a3f`, pushed to main, ArgoCD self-heals) — validated with `helm template --kube-version v1.37.2`, which renders PVC `monitoring-grafana` and switches the Deployment volume to `persistentVolumeClaim`. Deployment (not StatefulSet), so no STS deletion needed; the rollout just creates the PVC and re-mounts it. **Alert rules and the Discord contact point must be re-created once manually** — the old emptyDir is gone and unrecoverable. From now on they survive restarts; consider also provisioning contact points via GitOps sidecar ConfigMaps so they live in git. Rollout verified: forced ArgoCD refresh, self-healed to rev `f173a3a`, app Synced/Healthy, PVC `monitoring-grafana` (5Gi, Longhorn) Bound, new pod `monitoring-grafana-65c58d8b76-xzzdr` 3/3 Running with `storage` volume now `persistentVolumeClaim: monitoring-grafana`, Grafana API `/api/health` returns 200.

## 2026-12-17

### Fixed

- Installed `nfs-common` on the three new k3s agent nodes 192.168.1.112 (boendal), .222 (bislipur), .198 (boindil) via Ansible (`ansible -i ansible-playbooks/inventory.yaml -b -m apt -a 'name=nfs-common state=present'`): after the descheduler moved shelfie pods off `bolofar`, `shelfie-api`/`shelfie-client` (RWX PVC `shelfie-covers`, served by Longhorn share-manager over NFS) got stuck `ContainerCreating` with `FailedMount ... mount failed: exit status 32` — same root cause as the 2026-12-14 `bolofar` incident (kubelet needs `/sbin/mount.nfs`). After install + pod restart, both pods Running and `shelfie` app Synced/Healthy. Also added a permanent `nfs-common` install task at the top of `ansible-playbooks/apt-upgrade.yaml` so all nodes get it on patching (closes the TODO from 2026-12-14). All 4 nodes verified to have nfs-common + /sbin/mount.nfs.

### Changed

- Longhorn now uses all 4 cluster nodes for storage automatically: the three new agents joined with `longhorn-manager` DaemonSets and their default disks registered as `Ready/Schedulable` (`nodes.longhorn.io` bislipur/boendal/boindil), and Longhorn placed **3 replicas on 3 distinct nodes** for every existing volume (verified via replica CRs: e.g. loki volume replicas on boindil/boendal/bolofar, all RW in the engine's replicaModeMap, volume robustness `healthy` — the old permanent `degraded` from the single-node era is gone). No StorageClass change was needed: the `longhorn` StorageClass already has `numberOfReplicas: 3` and `defaultReplicaCount` defaults to 3. Pinned `defaultSettings.defaultReplicaCount: "3"` in `argocd/longhorn-application.yaml` (validated with `helm template --kube-version v1.37.2`, renders `default-replica-count: "3"` into the manager config; committed/pushed) so a future chart upgrade can't silently change it. New volumes (and any volume that needs replica rebuild) will now be fully redundant across nodes instead of degraded.

### Added

- Installed **kubernetes-sigs descheduler v0.37.0** as ArgoCD `Application` `descheduler` (new manifest `argocd/descheduler-application.yaml`, applied via `kubectl apply -f` so ArgoCD tracks it; automated sync + selfHeal + prune, namespace `kube-system`, committed and pushed to main): upstream Helm chart from `https://kubernetes-sigs.github.io/descheduler/`, `kind: CronJob` running every 10 min (`*/10 * * * *`), policy `descheduler/v1alpha2` with `LowNodeUtilization` (thresholds 20/20/20%, target 50/50/50% cpu/mem/pods), `RemoveDuplicates`, restart/taint/affinity/antiAffinity/topologySpread cleanup strategies, and `maxNoOfPodsToEvictPerNode: 5` to avoid draining a node in one pass. DefaultEvictor protects `PodsWithLocalStorage` and (extraEnabled) `PodsWithPVC`, so stateful workloads (prometheus/loki/tempo/grafana/shelfie-db) are never auto-evicted. Validated with `helm template` (renders CronJob + ConfigMap policy + RBAC, schedule confirmed). Purpose: after joining agents boendal/bislipur/boindil, rebalance existing pods off memory-pressured `bolofar` — new nodes alone don't move running workloads. Note: upstream chart only renders its ServiceMonitor in `kind: Deployment` mode, so no ServiceMonitor is deployed with CronJob mode; descheduler pods still expose `/metrics` on :10258 while running. App shows Synced/Healthy; CronJob `kube-system/descheduler` scheduled `*/10 * * * *` with image v0.37.0.

### Added

- Joined three new Ubuntu hosts to the k3s cluster as **agent (worker) nodes** via the upstream `k3s-ansible` playbooks: added 192.168.1.112 (`boendal`), 192.168.1.222 (`bislipur`), 192.168.1.198 (`boindil`) under a new `agent:` group in the local `k3s-ansible/inventory.yml` (gitignored working copy), then ran `ansible-playbook -i inventory.yml playbooks/site.yml --limit agent` from `k3s-ansible/` — prereq role (sysctls, policycoreutils) + `k3s_agent` role (install script `INSTALL_K3S_EXEC=agent --server https://192.168.1.111:6443`, join token from inventory var, systemd `k3s-agent` enabled/started). Recap: ok=20 changed=7 failed=0 on all three. `kubectl --context k3s-ansible get nodes` now shows all four nodes `Ready` at v1.37.2+k3s1 (`bolofar` remains the only control-plane — the server has no `cluster-init`, i.e. embedded SQLite, so only agents can be added without a cluster rebuild), `k3s-agent` service active on each, and all pods across namespaces Running (new-node DaemonSets: longhorn-manager/csi-plugin/engine-image, svclb-traefik, loki-canary). Why: grow the single-node cluster to relieve `bolofar`'s memory pressure by spreading workloads onto the 3 new 6.8Gi nodes. Note: join token is currently a weak literal in `k3s-ansible/inventory.yml` (redacted here) — rotate it and move to ansible-vault later.

### Changed

- Patched all four Ubuntu hosts (192.168.1.111, .112, .222, .198) via Ansible playbook `ansible-playbooks/apt-upgrade.yaml` (`ansible-playbook -i inventory.yaml apt-upgrade.yaml`, serial 25%): apt cache update, `dist-upgrade`, autoremove+purge, autoclean on each host; recap ok=9 changed=1-2 failed=0 on all four, no reboots required (`/var/run/reboot-required` absent everywhere). Before the run, fixed `ansible-playbooks/inventory.yaml` — the newly added hosts were listed as bare YAML lines, which the inventory plugin parsed as a single bogus hostname; added the required trailing colons so each IP is its own host (verified with `ansible-inventory --graph`).

### Fixed

- Configured passwordless sudo for user `mrnda` on the three newly added hosts 192.168.1.112, .222, .198 via Ansible ad-hoc command writing `/etc/sudoers.d/mrnda-nopasswd` (`mrnda ALL=(ALL) NOPASSWD:ALL`, mode 0440) — previously `become: yes` in the playbook failed there with `sudo: interactive authentication is required`, which aborted the serial run after the first host. The existing host 192.168.1.111 already had NOPASSWD sudo. The become password was supplied at runtime only and is not stored anywhere. Verified with `sudo -n true` on all three hosts.

## 2026-12-14

### Changed

- Reduced Prometheus memory/disk footprint to ease the node's memory pressure (`monitoring/values.yaml`, pushed to main, ArgoCD `monitoring` app self-heals): under `kube-prometheus-stack.prometheus.prometheusSpec` set `retention: 5d` (was 10d), `retentionSize: 6GB`, `scrapeInterval: 60s` + `evaluationInterval: 60s` (were 30s), and `resources` requests 100m/512Mi with a 1500Mi memory limit (previously none, so Prometheus ran unbounded at ~1Gi RSS — the single biggest pod on the 5.2Gi node `bolofar`, which sits at ~80% memory). Validated with `helm template` (rendered Prometheus CR shows all values). Expected effect: TSDB head/block memory and scrape CPU roughly halve; the limit guarantees a runaway Prometheus gets OOM-killed by containerd instead of triggering kubelet node-level eviction. No StatefulSet structural change, so no STS delete needed.

### Changed

- Moved Tempo storage from ephemeral to a persistent Longhorn PVC (`monitoring/values.yaml`, commit `c5e5417`): enabled `tempo.persistence` (PVC `storage-monitoring-tempo-0`, 10Gi RWO longhorn) mounted at `/var/tempo`, and relocated the metrics-generator storage from the emptyDir-backed `/tmp/tempo-metrics-generator` + `/tmp/traces` to `/var/tempo/metrics-generator` + `/var/tempo/metrics-generator-traces`. Previously trace blocks/WAL lived in the container writable layer and an emptyDir, so all traces were lost on every pod restart or node reboot. Validated with `helm template` (installed helm v3.16.4 to ~/.local/bin — was missing from the host). StatefulSet `volumeClaimTemplates` is an immutable field, so the migration needed a one-time `kubectl delete sts monitoring-tempo --cascade=orphan` (ArgoCD auto-sync was failing on the STS patch) followed by ArgoCD selfHeal recreating the STS with the PVC template; the recreated STS adopted the orphaned pod with its old template, so the pod was deleted once to force recreation from the new template. Result: PVC Bound (Longhorn volume `pvc-8e160ff8-...`, ~239Mi written), tempo-0 Ready with the PVC mounted, traces ingesting and `traces_spanmetrics_calls_total` flowing to Prometheus; `monitoring` app Synced/Healthy. Note: the new Longhorn volume shows robustness `degraded` like all other volumes here — the longhorn StorageClass defaults to 3 replicas on a single-node cluster, so 2 replicas are unschedulable (harmless but noisy; consider setting `numberOfReplicas: 1` in the StorageClass).

### Fixed

- Fixed ArgoCD `monitoring` app Degraded (Grafana pod `monitoring-grafana-5fff8c4bc6-j6rjf` stuck in `CreateContainerConfigError: secret "monitoring-grafana" not found`): the previous `existingSecret` fix stopped the chart from rendering the admin secret, but ArgoCD then **pruned** the secret on the next sync since it had tracked it before — the running old-replica pod kept serving, but the new ReplicaSet's pod (grafana + both kiwigrid sidecars read `admin-user`/`admin-password` from it) could never start. Recreated secret `monitoring/monitoring-grafana` via `kubectl create secret generic` with `admin-user`/`admin-password` recovered (without printing them) from `GRAFANA_API_USERNAME`/`GRAFANA_API_PASSWORD` env of the still-running old pod `monitoring-grafana-dd4894bdd-8kntm` container `grafana-sc-datasources` — same password as Grafana's internal DB, so no 401 rotation; new pod went 3/3 Ready and rollout completed (old ReplicaSet scaled away). The recreated secret is untracked by ArgoCD, so it will not be pruned again.

- Fixed RWX volume `shelfie-covers` (Longhorn `pvc-35a42364-...`) stuck with share-manager crash-looping (ganesha `Recovery backend initialization failed` → kubelet `MountVolume ... share not yet available` on new shelfie-api/client pods → `shelfie` app Degraded): ganesha calls `http://longhorn-recovery-backend:9503/v1/recoverybackend`, but the default `longhorn-manager` NetworkPolicy refused that ingress from share-manager pods (proven: refused from pod, answered from node; upstream longhorn/longhorn#14184). The fix (`networkPolicies.restrictInternalTraffic: false`, which renders the permissive `longhorn-recovery-backend` NetworkPolicy) had already been committed to `argocd/longhorn-application.yaml` but never synced (no automated sync on that app). Triggered manual sync via argocd CLI (`argocd app sync longhorn`, logged in with `argocd-initial-admin-secret` over a temporary port-forward) → NetworkPolicy `longhorn-recovery-backend` created. The share came up fully after the node reboot (user-initiated kernel update at 20:14, clean shutdown per auth log): ShareManager state `running`, `shelfie` app Synced/Healthy.

- Observed (context for the above, no change made): the node `bolofar` (5.2Gi RAM) is under sustained memory pressure — PSI full ~10%, 2Gi swap in use, and liveness/readiness probe timeouts causing synchronized restart waves across unrelated components (csi-* sidecars, cnpg-controller-manager, argocd-image-updater, kube-prometheus-operator: 21+ restarts). Prometheus 30d/20Gi retention, Tempo on tmpfs (RAM-backed), Grafana and ArgoCD (~955Mi+455Mi+434Mi+379Mi) do not fit comfortably; consider shrinking Prometheus retention, moving Tempo storage off tmpfs, and trimming 3x CSI sidecar replicas before the pressure causes real data-path failures. The kernel-update reboot (user-initiated via Ansible `shutdown -r 0 "Rebooting for kernel update"`) temporarily cleared the pressure.

- Installed `nfs-common` on node `bolofar` (192.168.1.111) via `ssh 192.168.1.111 'sudo apt-get install -y nfs-common'` (apt package, provides `/sbin/mount.nfs`) — Longhorn serves ReadWriteMany volumes over NFS via its share-manager, and the k3s node was missing the `mount.nfs` helper, so mounting the new `shelfie-covers` RWX PVC failed with `mount -t nfs ... bad option; ... you might need a /sbin/mount.<type> helper program` (kubelet `FailedMount` on the shelfie-api/shelfie-client pods; share-manager ganesha also logged errors while the node briefly went NotReady). After installing, the PVC mounted and the new shelfie-api/shelfie-client pods came up. Should be automated: add an Ansible task (e.g. in `ansible-playbooks/`) installing `nfs-common` on all k3s nodes so future nodes get it at provisioning time.

## 2026-12-13

### Added

- Added GitOps-managed Prometheus scrape configs for Longhorn, ArgoCD and CloudNativePG: new `monitors/` directory in `home-infra-gitops` with `longhorn-system/longhorn-manager.yaml` (ServiceMonitor on `longhorn-backend:9500/metrics`), `argocd/argocd-metrics.yaml` (ServiceMonitors for application-controller :8082, server :8083, notifications :9001), `cnpg-system/cnpg-operator.yaml` (PodMonitor on operator pod :8080/metrics) and `shelfie/cnpg-instance.yaml` (PodMonitor on `cnpg.io/cluster=shelfie-db` pods :9187/metrics), plus four ArgoCD Applications (`argocd/monitors-{longhorn,argocd,cnpg,shelfie}-application.yaml`, automated sync/selfHeal/prune, one per destination namespace since an Application has a single destination) — committed, pushed to main, and applied with `kubectl apply` so ArgoCD syncs them. Prometheus already selects all ServiceMonitors/PodMonitors cluster-wide (`serviceMonitorSelectorNilUsesHelmValues: false`), so the new targets (longhorn_*, argocd_*, cnpg_*, pg_*) start flowing into Prometheus/Grafana with no values change.

- Added NetworkPolicy `longhorn-manager-allow-prometheus` (manifest `monitors/longhorn-system/longhorn-manager-networkpolicy.yaml`, synced by ArgoCD Application `monitors-longhorn`) allowing ingress to longhorn-manager pods on port 9500 from Prometheus pods in the `monitoring` namespace — Longhorn's default `longhorn-manager` NetworkPolicy blocks all other ingress, so Prometheus scrapes to `longhorn-backend:9500/metrics` were connection-refused; target now `up` and `longhorn_*` metrics flowing.

### Fixed

- Fixed latent Grafana admin-password rotation bug in `monitoring/values.yaml`: the file had two duplicate `grafana:` keys (last one won, silently dropping credentials config) and used the wrong key path `existingSecret` where kube-prometheus-stack's grafana subchart expects `admin.existingSecret` — so the chart still rendered a random `admin-password` into secret `monitoring-grafana` on every sync, desyncing it from Grafana's internal DB (the recurring 401s). Merged both `grafana:` blocks into one and set `admin.existingSecret: monitoring-grafana` (+ `userKey`/`passwordKey`). Validated with `helm template`: the admin Secret is no longer rendered by the chart and the Deployment reads `admin-user`/`admin-password` from the existing `monitoring/monitoring-grafana` secret; Loki/Tempo datasources and Tempo exemplar link unchanged. Committed and pushed to `home-infra-gitops` (main) — ArgoCD will sync; password should now be stable across syncs.

- Fixed Tempo TraceQL metrics queries (`... | rate() by(...)`) failing with "error querying generators in Querier.queryRangeRecent: error finding generators: empty ring". Root cause was twofold, both fixed in `monitoring/values.yaml` (pushed to `home-infra-gitops`, ArgoCD self-healed): (1) `tempo.tempo.metricsGenerator.enabled: true` with remote-write to `monitoring-kube-prometheus-prometheus.monitoring.svc:9090/api/v1/write` so the generator block renders and the ring has an ACTIVE instance; (2) processors enabled via `tempo.tempo.overrides.defaults.metrics_generator.processors: [service-graphs, span-metrics, local-blocks]` — processors are off by default and local-blocks is required for `| rate()` on recent data in Tempo 2.x. Verified: the failing query now returns HTTP 200, and Prometheus receives `traces_spanmetrics_calls_total` / `traces_service_graph_request_total` via remote write.

### Added

- Drafted and applied ArgoCD Application `monitoring` (manifest `argocd/monitoring-application.yaml`) deploying the full Grafana stack into namespace `monitoring`: kube-prometheus-stack (Prometheus 30d/20Gi, Grafana 5Gi, Alertmanager 2Gi), Loki SingleBinary (20Gi, filesystem storage), Tempo (20Gi) — via `kubectl apply`, automated sync/selfHeal/prune.

### Removed

- Deleted ArgoCD Application `monitoring` and namespace `monitoring` (cascade removed all Prometheus/Grafana/Alertmanager/Loki/Tempo pods, PVCs and Longhorn PVs); deleted the draft manifest `argocd/monitoring-application.yaml`. Cluster restored to pre-monitoring state — only `cloudnative-pg-operator`, `longhorn` and `shelfie` Applications remain in ArgoCD.

### Added

- Copied the monitoring umbrella Helm chart from `old-infra-gitops/monitoring` to `local-infra/monitoring/` (source untouched) and bumped dependency versions to latest: kube-prometheus-stack 67.3.1→96.2.1, loki 6.24.0→21.6.7 (repo moved to grafana-community/helm-charts), tempo 1.16.0→1.26.5 (repo moved to grafana-community/helm-charts). Repo-only change; not applied to the cluster.

### Added

- Initialized git in `local-infra/` (branch `main`), added `.gitignore` excluding `k3s-ansible/` (nested upstream clone) and `monitoring/charts/`+`Chart.lock` (vendored helm deps not committed), committed all manifests and pushed to GitHub repo `github.com/mrnustik/home-infra-gitops` (renamed from `local-infra`, visibility set to public). Repo-only change; cluster untouched.

### Added

- Created `argocd/monitoring-application.yaml`: ArgoCD Application `monitoring` pointing at `monitoring/` path in `github.com/mrnustik/home-infra-gitops` (main), destination namespace `monitoring`, automated sync/selfHeal/prune. Committed and pushed to the repo. Registered the public repo in ArgoCD (HTTPS, no credentials needed) and applied the Application to the cluster via `kubectl apply` — ArgoCD is syncing the stack (kube-prometheus-stack 96.2.1 + loki 21.6.7 + tempo 1.26.5) into namespace `monitoring`.

### Changed

- Disabled Loki chunks/results memcached caches in `monitoring/values.yaml` (single node ran out of schedulable memory; node at 81% RAM) and pushed to `home-infra-gitops` — ArgoCD self-healed the change. Loki itself is Running 2/2; full stack Synced.

### Changed

- Removed Loki memcached chunks/results caches (values + deleted leftover StatefulSets/Services that ArgoCD prune kept recreating due to a stale sync revision). Monitoring stack now fully Running and Healthy in namespace `monitoring`: Prometheus, Grafana, Alertmanager, Loki (2/2), Tempo, node-exporter. Node `bolofar` at 80% memory. Git history author rewritten to Michal Mrnuštík and force-pushed.

### Ops

- Ran `scripts/cluster-dashboards.sh up`: all 7 port-forwards active and verified (longhorn :8081 200, argocd :8443 307, grafana :3000 302, prometheus :9090 302, alertmanager :9093 ready, loki :3100 ready, tempo :3200 ready). Grafana/alertmanager/loki/tempo forwards initially died (stale PIDs from an earlier session); restarted successfully. Read-only check, no cluster changes.

### Changed

- Stopped Grafana admin password rotating on every ArgoCD sync: switched `monitoring/values.yaml` from generated `adminPassword` to `existingSecret: monitoring-grafana`, so the chart reuses the existing secret (current password <redacted>, user `admin`) instead of regenerating. Stack Synced/Healthy; password verified stable across syncs. Pushed to home-infra-gitops.

### Fixed

- Grafana login was broken (401) because the secret password and Grafana's internal DB password had diverged across syncs. Reset by writing `admin-user`/`admin-password` into secret `monitoring-grafana` (`admin` / <redacted>), force-restarting Grafana pods, and re-establishing the port-forward. Login verified via `/api/user` (200). Password now stable across ArgoCD syncs thanks to `existingSecret`.

### Fixed

- Grafana 401 again: a later ArgoCD sync had re-rotated the secret password (<redacted>) out of sync with Grafana's internal DB password. Replaced secret `monitoring-grafana` with `admin`/<redacted>, force-deleted the Grafana pod so it picks up the secret on boot, restarted the port-forward. Login API returns 200.

### Security

- Redacted all Grafana admin passwords from CHANGELOG.md and rewrote git history (filter-branch) so no plaintext password remains in any commit; force-pushed to public repo `home-infra-gitops`. Rotated the Grafana admin password to a new random value (stored only locally in the session temp dir, not in git); login verified via API (200).

### Notes

- Loki chart v6.46.0 (Loki 3.5.7) generated an invalid `common.storage.filesystem.directory` config field causing CrashLoopBackOff; worked around with `loki.structuredConfig`, but the stack was rolled back per user request before reaching a fully healthy state.

### Baseline (pre-existing, not applied by the assistant)

- ArgoCD Applications already managing the cluster: `cloudnative-pg-operator` (cnpg-system, manifests in `argocd/cloudnative-pg-application.yaml`) and `longhorn` (longhorn-system, manifests in `argocd/longhorn-application.yaml`).
- Node `bolofar` (control-plane), k3s v1.37.2+k3s1, 50 days uptime.

### Added

- Established this changelog and the policy above, so every future cluster change gets a changelog entry (file: `CHANGELOG.md` at repo root).
