# Capturing OpenFlow and VXLAN with Wireshark

The nodes ship with `tcpdump`. The quickest way:

```powershell
.\sdn capture openflow 15    # reconnects node1 + adds/removes a rule while capturing -> captures\openflow-<date>.pcap
.\sdn capture vxlan 10       # pings through the tunnel while capturing          -> captures\vxlan-<date>.pcap
```

Manual equivalent below.

## 1. OpenFlow channel (controller ⇄ switch)

```bash
docker exec -d node1 tcpdump -i eth0 -w /tmp/openflow.pcap tcp port 6653
# generate events: restart the switch connection, ping, block/unblock
docker exec node1 ovs-vsctl del-controller br-int
docker exec node1 ovs-vsctl set-controller br-int tcp:172.33.0.10:6653
bash scripts/linux/firewall.sh block && bash scripts/linux/firewall.sh unblock
docker exec node1 pkill tcpdump
docker cp node1:/tmp/openflow.pcap .
```

Wireshark display filter: **`openflow_v4`**

| Message | When you see it | What to look at |
|---|---|---|
| `OFPT_HELLO` | Connection start | `version: 1.3 (0x04)` on both sides |
| `OFPT_FEATURES_REQUEST/REPLY` | Right after Hello | `datapath_id: 0x0000000000000001` |
| `OFPT_FLOW_MOD` (table-miss) | After features | `priority 0`, action `OUTPUT CONTROLLER` |
| `OFPT_PACKET_IN` | First ARP / ping | `reason: OFPR_NO_MATCH`, the encapsulated frame |
| `OFPT_FLOW_MOD` (learned) | After Packet-In | `priority 1`, match on in_port / eth addresses |
| `OFPT_FLOW_MOD` **ADD** | `firewall.sh block` | `priority 200`, match `ip_proto=1`, **no instructions** (drop) |
| `OFPT_FLOW_MOD` **DELETE_STRICT** | `firewall.sh unblock` | same match and priority |
| `OFPT_ECHO_REQUEST/REPLY` | Every few seconds | Keep-alive |

## 2. VXLAN overlay

```bash
docker exec -d node1 tcpdump -i eth0 -w /tmp/vxlan.pcap udp port 4789
docker exec node1 ping -c 5 10.0.0.2
docker exec node1 pkill tcpdump
docker cp node1:/tmp/vxlan.pcap .
```

Display filter: **`vxlan`**. Each packet shows the encapsulation stack:

```
Ethernet  (172.33.0.11 MAC → 172.33.0.12 MAC)       ← underlay
 └ IPv4    172.33.0.11 → 172.33.0.12
   └ UDP   dst port 4789
     └ VXLAN  VNI = 100
       └ Ethernet (node1 br-int MAC → node2 br-int MAC)   ← overlay
         └ IPv4 10.0.0.1 → 10.0.0.2
           └ ICMP echo request / reply
```

Overhead = 14 (outer Ethernet) + 20 (IP) + 8 (UDP) + 8 (VXLAN) = 50 bytes → overlay MTU 1450.

While the firewall is **blocking**, the capture on node1's `eth0` shows **no** VXLAN packets for the ping: the echo requests are dropped inside `br-int` before reaching the tunnel.
