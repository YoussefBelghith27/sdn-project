#!/bin/bash
# =====================================================================
#  sdn.sh - Linux / macOS / Git Bash equivalent of tools/sdn-cli.ps1
#  usage: bash sdn.sh <command> [options]      (bash sdn.sh help)
# =====================================================================
set -u
ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT"

G='\033[0;32m'; R='\033[0;31m'; Y='\033[1;33m'; B='\033[1;36m'; N='\033[0m'
info()  { echo -e "${B}[..]${N} $*"; }
ok()    { echo -e "${G}[OK]${N} $*"; }
warn()  { echo -e "${Y}[!!]${N} $*"; }
fail()  { echo -e "${R}[KO]${N} $*"; exit 1; }
title() { echo; echo -e "${Y}=== $* ===${N}"; }

# ---- configuration: defaults, overridden by .env ----
SDN_SUBNET=172.33.0.0/24; RYU_IP=172.33.0.10; NODE1_IP=172.33.0.11; NODE2_IP=172.33.0.12
NODE1_OVERLAY_IP=10.0.0.1; NODE2_OVERLAY_IP=10.0.0.2; OVERLAY_PREFIX=24
VXLAN_VNI=100; VXLAN_PORT=4789; OVERLAY_MTU=1450
REST_BIND=127.0.0.1; REST_PORT=8080; OPENFLOW_PORT=6653; FW_PRIORITY=200
load_env() { [ -f .env ] && { set -a; . ./.env; set +a; }; return 0; }
load_env

fw() { docker exec ryu-controller python /tools/fwctl.py "$@"; }

assert_docker() {
  command -v docker >/dev/null || fail "Docker is not installed"
  docker info >/dev/null 2>&1 || fail "Docker daemon is not running"
  docker compose version >/dev/null 2>&1 || fail "'docker compose' (v2) not found"
}
assert_running() {
  for c in ryu-controller node1 node2; do
    [ "$(docker inspect -f '{{.State.Running}}' "$c" 2>/dev/null)" = "true" ] || fail "Container $c is not running. Run: bash sdn.sh setup"
  done
}
ping_ok() { docker exec "${1:-node1}" ping -c "${3:-2}" -W 2 "${2:-$NODE2_OVERLAY_IP}" >/dev/null 2>&1; }
wait_switches() {
  info "Waiting for node1 and node2 to connect to Ryu (OpenFlow)..."
  for _ in $(seq 1 30); do
    fw switches 2>/dev/null | grep -q '\[1, 2\]' && { ok "Both switches connected (DPID 1 and 2)"; return 0; }
    sleep 3
  done
  warn "Switches not connected after 90 s. Try: bash sdn.sh logs"; return 1
}
wait_ping() {
  info "Waiting for the VXLAN tunnel (ping $NODE1_OVERLAY_IP -> $NODE2_OVERLAY_IP)..."
  for _ in $(seq 1 10); do
    ping_ok node1 "$NODE2_OVERLAY_IP" 1 && { ok "Ping through VXLAN works"; return 0; }
    sleep 4
  done
  warn "No ping after 40 s. Try: bash sdn.sh status"; return 1
}

usage() {
  cat <<EOF

  SDN lab - Ryu + Open vSwitch + VXLAN          usage: bash sdn.sh <command> [options]

  LIFECYCLE   setup | up | down | reset | clean [--yes] | config
  CHECKS      status | test | ping [node]
  FIREWALL    block   PROTO [--src IP] [--dst IP] [--port N] [--switch DPID|all]
              unblock PROTO [same options]
              rules | flush | flows [--switch N]        PROTO = icmp|tcp|udp|ip
  DIAGNOSTIC  logs [service] | capture vxlan|openflow [seconds]

  examples:   bash sdn.sh setup
              bash sdn.sh block icmp --src $NODE1_OVERLAY_IP --dst $NODE2_OVERLAY_IP
              bash sdn.sh block tcp --dst $NODE2_OVERLAY_IP --port 22
              bash sdn.sh rules && bash sdn.sh flush

EOF
}

do_setup() {
  title "1/4 Prerequisites"; assert_docker; ok "Docker is running"
  if [ ! -f .env ]; then cp .env.example .env; load_env; ok "Created .env from .env.example"; else ok ".env found"; fi
  title "2/4 Build and start"; docker compose up --build -d || fail "docker compose failed"; ok "Containers started"
  title "3/4 OpenFlow + VXLAN"; wait_switches; s=$?; wait_ping; p=$?
  title "4/4 Ready"
  [ $s -eq 0 ] && [ $p -eq 0 ] && ok "Lab ready" || warn "Lab started but not fully ready - see bash sdn.sh status"
  echo
  echo "  Ryu REST API : http://$REST_BIND:$REST_PORT/stats/switches"
  echo "  Next steps   : bash sdn.sh test   |   bash sdn.sh ping (terminal 1) + bash sdn.sh block icmp (terminal 2)"
}

do_status() {
  assert_docker
  title "Containers"; docker compose ps
  title "OpenFlow connections"
  for n in node1 node2; do
    show=$(docker exec "$n" ovs-vsctl show 2>/dev/null)
    echo "$show" | grep -q "is_connected: true" && ok "$n connected to Ryu" || warn "$n NOT connected to Ryu"
    echo "$show" | grep -q vxlan0 && ok "$n has vxlan0 on br-int" || warn "$n has no vxlan0 port"
  done
  fw switches
  title "Overlay (VNI $VXLAN_VNI)"
  ping_ok node1 "$NODE2_OVERLAY_IP" 1 && ok "node1 ($NODE1_OVERLAY_IP) -> node2 ($NODE2_OVERLAY_IP) : ping OK" \
    || warn "node1 -> node2 : no reply (blocked by a firewall rule, or tunnel down)"
  title "Firewall rules"; fw rules
}

do_capture() {
  assert_docker; assert_running
  mode="${1:-vxlan}"; sec="${2:-15}"; mkdir -p captures
  file="captures/$mode-$(date +%Y%m%d-%H%M%S).pcap"
  case "$mode" in
    vxlan)    filter="udp port $VXLAN_PORT"; wf="vxlan"
              docker exec -d node1 ping -c "$sec" "$NODE2_OVERLAY_IP" ;;
    openflow) filter="tcp port 6653"; wf="openflow_v4"
              docker exec -d node1 sh -c "sleep 2; ovs-vsctl del-controller br-int; sleep 1; ovs-vsctl set-controller br-int tcp:$RYU_IP:6653; sleep 2; ping -c 3 $NODE2_OVERLAY_IP"
              docker exec -d ryu-controller sh -c "sleep 8; python /tools/fwctl.py block icmp --switch 1; sleep 2; python /tools/fwctl.py unblock icmp --switch 1" ;;
    *) fail "usage: bash sdn.sh capture vxlan|openflow [seconds]" ;;
  esac
  info "Capturing '$filter' on node1/eth0 for $sec s..."
  docker exec node1 timeout "$sec" tcpdump -i eth0 -nn -U -w /tmp/capture.pcap $filter
  docker cp node1:/tmp/capture.pcap "$file" >/dev/null && ok "Saved $file - open it in Wireshark (filter: $wf)"
}

cmd="${1:-help}"; [ $# -gt 0 ] && shift
case "$cmd" in
  help|-h|--help) usage ;;
  setup)   do_setup ;;
  up)      assert_docker; docker compose up -d && wait_switches ;;
  down)    assert_docker; docker compose down ;;
  status)  do_status ;;
  test)    assert_docker; assert_running; bash "$ROOT/testsdn.sh" ;;
  ping)    assert_running; n="${1:-node1}"; [ "$n" = node2 ] && dst=$NODE1_OVERLAY_IP || dst=$NODE2_OVERLAY_IP
           echo "Continuous ping $n -> $dst over VXLAN (Ctrl+C to stop)"; docker exec -it "$n" ping "$dst" ;;
  block|unblock|rules|flush|flows|switches) assert_running; fw "$cmd" "$@" ;;
  logs)    docker compose logs --tail 100 "$@" ;;
  capture) do_capture "$@" ;;
  reset)   assert_docker
           docker inspect ryu-controller >/dev/null 2>&1 && fw flush
           docker compose up --build -d --force-recreate || fail "docker compose failed"
           wait_switches; wait_ping ;;
  clean)   if [ "${1:-}" != "--yes" ]; then read -rp "Delete the lab containers, network and images? (y/N) " a; [ "$a" = y ] || exit 0; fi
           assert_docker; docker compose down --rmi local --remove-orphans && ok "Lab removed (.env and captures kept)" ;;
  config)  title "Active configuration"
           for v in SDN_SUBNET RYU_IP NODE1_IP NODE2_IP NODE1_OVERLAY_IP NODE2_OVERLAY_IP OVERLAY_PREFIX VXLAN_VNI VXLAN_PORT OVERLAY_MTU REST_BIND REST_PORT OPENFLOW_PORT FW_PRIORITY; do
             printf "  %-18s %s\n" "$v" "${!v}"; done ;;
  *) warn "Unknown command '$cmd'"; usage; exit 1 ;;
esac
