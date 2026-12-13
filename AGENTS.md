# AGENTS.md — conventions for agents working in this repo

## Changelog policy (mandatory)

- **Every change made to the Kubernetes cluster must be logged in `CHANGELOG.md`** in the same session as the change, before doing anything else.
- One bullet per change, grouped under `## YYYY-MM-DD`, newest first, with what/how/why.
- Read-only kubectl commands are not changes. Reverts get their own entry; never delete history.
- **Never put credentials, tokens, or passwords in any committed file** — including `CHANGELOG.md`. Use `<redacted>`.

## GitOps layout

- `argocd/` — one ArgoCD `Application` manifest per app, pointing at a path in this repo (`https://github.com/mrnustik/home-infra-gitops.git`, branch `main`).
- `monitoring/` — umbrella Helm chart (kube-prometheus-stack, loki, tempo). Vendored deps in `monitoring/charts/` and `Chart.lock` are gitignored; run `helm dependency build` locally.
- `ansible-playbooks/` — Ansible playbooks + inventory.
- `scripts/cluster-dashboards.sh` — port-forwards to cluster UIs (`up`/`down`/`status`/`list`).
- `k3s-ansible/` — upstream clone, reference only, gitignored.

## Working rules

- Commit with the repo git identity (Michal Mrnuštík <michal.mrnustik@outlook.com>); push to `origin main`.
- Validate Helm changes with `helm template` before pushing; ArgoCD syncs automatically (selfHeal + prune).
- Cluster context: `k3s-ansible`, single node `bolofar` (k3s v1.37.2), Longhorn storage, Traefik ingress.
- Grafana admin credentials live only in the `monitoring-grafana` secret in the cluster — never in git.
