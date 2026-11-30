#!/bin/bash
# SDN firewall control (Linux/macOS equivalent of scripts/windows/demo-firewall.bat)
# Usage: bash scripts/linux/firewall.sh {block|unblock|flows|switches}
set -e

API="http://localhost:8080"
# ICMP from node1 (10.0.0.1) to node2 (10.0.0.2), installed on switch DPID 1
MATCH='"match":{"dl_type":2048,"nw_src":"10.0.0.1","nw_dst":"10.0.0.2","nw_proto":1}'

rest() {  # rest <endpoint> <json>  -- called from inside the controller container
  docker exec ryu-controller curl -s -X POST -H "Content-Type: application/json" \
    -d "$2" "${API}$1"
}

case "$1" in
  block)
    rest /stats/flowentry/add "{\"dpid\":1,\"priority\":200,${MATCH},\"actions\":[]}"
    echo "[BLOCKED] ICMP DROP rule installed on DPID 1 (priority 200) - ping stops"
    ;;
  unblock)
    rest /stats/flowentry/delete_strict "{\"dpid\":1,\"priority\":200,${MATCH}}"
    echo "[UNBLOCKED] DROP rule removed - ping resumes"
    ;;
  flows)
    docker exec node1 ovs-ofctl -O OpenFlow13 dump-flows br-int
    ;;
  switches)
    docker exec ryu-controller curl -s "${API}/stats/switches"; echo
    ;;
  *)
    echo "Usage: $0 {block|unblock|flows|switches}"
    exit 1
    ;;
esac
