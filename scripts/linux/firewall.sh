#!/bin/bash
# Kept for compatibility - the firewall now lives in bash sdn.sh (any protocol / IP / port).
#   bash scripts/linux/firewall.sh block|unblock   -> ICMP node1 -> node2 (classic demo)
#   bash scripts/linux/firewall.sh <any sdn.sh firewall command>
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
NODE1_OVERLAY_IP=10.0.0.1; NODE2_OVERLAY_IP=10.0.0.2
[ -f "$ROOT/.env" ] && { set -a; . "$ROOT/.env"; set +a; }

case "${1:-}" in
  block|unblock) if [ $# -eq 1 ]; then
                   exec bash "$ROOT/sdn.sh" "$1" icmp --src "$NODE1_OVERLAY_IP" --dst "$NODE2_OVERLAY_IP"
                 fi ;;
esac
exec bash "$ROOT/sdn.sh" "${@:-rules}"
