#!/usr/bin/env bash
# Prepare port-forwards to cluster dashboards/monitoring services.
#
# Usage:
#   ./cluster-dashboards.sh up      # start all forwards in background
#   ./cluster-dashboards.sh down    # stop all forwards
#   ./cluster-dashboards.sh status  # show running forwards
#   ./cluster-dashboards.sh list    # list endpoints (default)

set -euo pipefail

PID_DIR="${XDG_RUNTIME_DIR:-/tmp}/cluster-dashboards"
mkdir -p "$PID_DIR"

# name|namespace|service|local_port|remote_port
SERVICES=(
  "longhorn|longhorn-system|longhorn-frontend|8081|80"
  "argocd|argocd|argocd-server|8443|443"
  "grafana|monitoring|monitoring-grafana|3000|80"
  "prometheus|monitoring|monitoring-kube-prometheus-prometheus|9090|9090"
  "alertmanager|monitoring|monitoring-kube-prometheus-alertmanager|9093|9093"
  "loki|monitoring|monitoring-loki|3100|3100"
  "tempo|monitoring|monitoring-tempo|3200|3200"
)

pid_file() { echo "$PID_DIR/$1.pid"; }

start_one() {
  local name="$1" ns="$2" svc="$3" lport="$4" rport="$5"
  local pf
  pf="$(pid_file "$name")"
  if [[ -f "$pf" ]] && kill -0 "$(cat "$pf")" 2>/dev/null; then
    echo "  $name: already running (pid $(cat "$pf"))"
    return
  fi
  kubectl port-forward -n "$ns" "svc/$svc" "$lport:$rport" >/dev/null 2>&1 &
  echo $! > "$pf"
  echo "  $name: http://localhost:$lport"
}

stop_one() {
  local pf
  pf="$(pid_file "$1")"
  if [[ -f "$pf" ]] && kill -0 "$(cat "$pf")" 2>/dev/null; then
    kill "$(cat "$pf")" 2>/dev/null || true
    rm -f "$pf"
    echo "  $1: stopped"
  else
    rm -f "$pf"
  fi
}

case "${1:-list}" in
  up)
    echo "Starting port-forwards:"
    for s in "${SERVICES[@]}"; do
      IFS='|' read -r name ns svc lport rport <<< "$s"
      start_one "$name" "$ns" "$svc" "$lport" "$rport"
    done
    ;;
  down)
    echo "Stopping port-forwards:"
    for s in "${SERVICES[@]}"; do
      IFS='|' read -r name _ <<< "$s"
      stop_one "$name"
    done
    ;;
  status)
    for s in "${SERVICES[@]}"; do
      IFS='|' read -r name ns svc lport rport <<< "$s"
      pf="$(pid_file "$name")"
      if [[ -f "$pf" ]] && kill -0 "$(cat "$pf")" 2>/dev/null; then
        echo "  $name: running -> http://localhost:$lport"
      else
        echo "  $name: stopped"
      fi
    done
    ;;
  list|*)
    echo "Cluster dashboard endpoints (run '$0 up' to start):"
    for s in "${SERVICES[@]}"; do
      IFS='|' read -r name ns svc lport rport <<< "$s"
      echo "  $name: http://localhost:$lport (svc/$svc -n $ns)"
    done
    ;;
esac
