#!/bin/bash
# Two-terminal live demo (Linux/macOS equivalent of scripts/windows/demo-start.bat)
#   Terminal 1: bash scripts/linux/demo.sh ping
#   Terminal 2: bash scripts/linux/demo.sh menu
set -e
DIR="$(cd "$(dirname "$0")" && pwd)"

case "$1" in
  ping)
    echo "=== TERMINAL 1: continuous ping node1 (10.0.0.1) -> node2 (10.0.0.2) over VXLAN ==="
    docker exec node1 ping 10.0.0.2
    ;;
  menu)
    bash "$DIR/firewall.sh" unblock >/dev/null 2>&1 || true   # reset any leftover rule
    while true; do
      echo
      echo "=== TERMINAL 2: SDN FIREWALL (Ryu REST API, OpenFlow 1.3) ==="
      echo "  [1] Block ping    [2] Unblock ping    [3] Show flows    [q] Quit"
      read -rp "  Choice: " c
      case "$c" in
        1) bash "$DIR/firewall.sh" block ;;
        2) bash "$DIR/firewall.sh" unblock ;;
        3) bash "$DIR/firewall.sh" flows ;;
        q|Q) exit 0 ;;
      esac
    done
    ;;
  *)
    echo "Usage: $0 {ping|menu}   (run each in its own terminal)"
    exit 1
    ;;
esac
