#!/bin/bash
# Two-terminal live demo (Linux/macOS equivalent of scripts/windows/demo-start.bat)
#   Terminal 1: bash scripts/linux/demo.sh ping
#   Terminal 2: bash scripts/linux/demo.sh menu
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
sdn() { bash "$ROOT/sdn.sh" "$@"; }

case "${1:-}" in
  ping) exec bash "$ROOT/sdn.sh" ping ;;
  menu)
    sdn flush >/dev/null 2>&1 || true   # start from a clean firewall
    while true; do
      echo
      echo "=== TERMINAL 2: SDN FIREWALL (Ryu REST API, OpenFlow 1.3) ==="
      echo "  [1] Block ping  [2] Unblock ping  [3] Block a TCP/UDP port  [4] Isolate (all IPv4)"
      echo "  [5] Rules       [6] OpenFlow table [7] Flush all rules       [q] Quit"
      read -rp "  Choice: " c
      case "$c" in
        1) sdn block icmp ;;
        2) sdn unblock icmp ;;
        3) read -rp "  Protocol (tcp/udp) [tcp]: " p; read -rp "  Destination port: " port
           [ -n "$port" ] && sdn block "${p:-tcp}" --port "$port" ;;
        4) sdn block ip ;;
        5) sdn rules ;;
        6) sdn flows ;;
        7) sdn flush ;;
        q|Q) exit 0 ;;
      esac
    done ;;
  *) echo "Usage: $0 {ping|menu}   (run each in its own terminal)"; exit 1 ;;
esac
