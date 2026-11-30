# Architecture

![Architecture](images/architecture.svg)

## 1. SDN in one picture

| | Traditional network | SDN (this project) |
|---|---|---|
| Where decisions are made | In every switch | In one controller (Ryu) |
| How rules are changed | CLI on each device | REST call → OpenFlow Flow-Mod |
| Network view | Local to each device | Global, at the controller |
| Changing behaviour | Often needs reconfiguration / restart | Live, in milliseconds |

- **Data plane** — Open vSwitch (`br-int`) forwards packets according to its flow table.
- **Control plane** — Ryu fills that flow table using **OpenFlow 1.3**.
- **Northbound API** — Ryu's `ofctl_rest` app exposes the flow table over HTTP, which is what makes the firewall "dynamic".

## 2. Components

### `ryu-controller` (`Dockerfile.ryu`)
- Base image `python:3.8-slim`, Ryu **4.34** with pinned dependencies (`pip 21.3.1`, `setuptools 58.2.0`, `eventlet 0.30.2`, `oslo.config 8.8.0`) — newer versions break Ryu.
- Started by docker-compose with two Ryu apps:
  - `ryu.app.simple_switch_13` — reactive L2 learning switch (Packet-In → learn MAC → install flow).
  - `ryu.app.ofctl_rest` — REST API to read and write flows (`/stats/switches`, `/stats/flow/<dpid>`, `/stats/flowentry/add`, `/stats/flowentry/delete_strict`, …).
- Listens on **TCP 6653** (OpenFlow, IANA port) and **TCP 8080** (REST). On your PC the REST API is published on `127.0.0.1:${REST_PORT}` only (`REST_BIND` in `.env`).
- Ships `tools/fwctl.py`, the firewall CLI used by `sdn block/unblock/rules/flush`.

### `node1` / `node2` (`Dockerfile.node` + `init-sdn.sh`)
- Ubuntu 22.04 with `openvswitch-switch`, `iproute2`, `iputils-ping`, `net-tools`, `tcpdump`.
- `privileged: true` — required to create OVS bridges, VXLAN interfaces and change sysctls.
- Configuration is injected through environment variables, filled by docker-compose from `.env` (see `.env.example`):

| Variable | node1 | node2 | Used for |
|---|---|---|---|
| `CONTROLLER_IP` | 172.33.0.10 | 172.33.0.10 | `ovs-vsctl set-controller` |
| `NODE_ID` | 1 | 2 | Datapath ID of `br-int` |
| `REMOTE_IP` | 172.33.0.12 | 172.33.0.11 | VXLAN remote endpoint |
| `LOCAL_IP` | 10.0.0.1 | 10.0.0.2 | Overlay address on `br-int` |
| `VXLAN_VNI` / `VXLAN_PORT` / `OVERLAY_MTU` | 100 / 4789 / 1450 | same | VXLAN tunnel parameters |

## 3. Addressing

Two layers of addressing coexist:

| Network | Subnet | Purpose |
|---|---|---|
| **Underlay** — Docker bridge `sdn-net` | 172.33.0.0/24 | Management, OpenFlow channel, and transport of the VXLAN packets |
| **Overlay** — VXLAN VNI 100 | 10.0.0.0/24 | The "virtual LAN" the nodes see; this is where the ping happens |

## 4. Node boot sequence (`init-sdn.sh`)

| Step | Action | Why |
|---|---|---|
| 1 | Disable IPv6 | Stops IPv6 multicast (33:33:xx) from flooding the controller with Packet-In |
| 2 | Create OVS DB, start `ovsdb-server` and `ovs-vswitchd` | No systemd inside the container |
| 3 | Delete any old `br-int` | Idempotent restarts |
| 4 | `add-br br-int`, `stp_enable=true`, `protocols=OpenFlow13` | Programmable bridge, loop protection, force OF 1.3 |
| 5 | `other-config:datapath-id=000000000000000N` | Predictable DPID (1 or 2) used by the REST API |
| 6 | `ip link add vxlan0 type vxlan id 100 dstport 4789 remote $REMOTE_IP dev eth0`, MTU 1450 | Kernel VXLAN tunnel endpoint (50-byte VXLAN overhead → 1500 − 50) |
| 7 | `add-port br-int vxlan0` | The tunnel becomes an OpenFlow port of the switch |
| 8 | `ip addr add $LOCAL_IP/24 dev br-int`, MTU 1450, up | The node's own overlay IP lives on the bridge's internal port |
| 9 | `set-controller tcp:$CONTROLLER_IP:6653`, `set-fail-mode secure` | Hand control to Ryu; in *secure* mode the switch forwards **nothing** on its own if the controller is gone |

The container then stays alive with `tail -f /dev/null`.

## 5. Packet path: `ping 10.0.0.2` from node1

```mermaid
sequenceDiagram
    participant H1 as node1 br-int (10.0.0.1)
    participant S1 as OVS node1 (DPID 1)
    participant C as Ryu
    participant S2 as OVS node2 (DPID 2)
    participant H2 as node2 br-int (10.0.0.2)
    H1->>S1: ARP who-has 10.0.0.2
    S1->>C: Packet-In (table-miss)
    C->>S1: Packet-Out FLOOD
    S1->>S2: via vxlan0 (UDP 4789, VNI 100)
    S2->>C: Packet-In
    C->>S2: Packet-Out FLOOD → H2
    H2-->>H1: ARP reply (same path back, MACs learned)
    C->>S1: Flow-Mod (priority 1, in_port/eth_src/eth_dst → output)
    C->>S2: Flow-Mod (priority 1)
    H1->>H2: ICMP echo request — now forwarded directly by OVS, no controller
    H2-->>H1: ICMP echo reply
```

After the first exchange, traffic is handled entirely in the data plane; the controller is only consulted for unknown flows.

## 6. Design choices

- **Kernel VXLAN interface attached to OVS** instead of an OVS `type=vxlan` port: simple, uses the standard Linux VXLAN driver, and the tunnel is still seen by OpenFlow as a normal port.
- **`fail-mode secure`**: demonstrates real SDN dependency — without Ryu, no forwarding.
- **Fixed DPIDs**: the REST calls target `dpid: 1` deterministically.
- **Static IPs in docker-compose**: the VXLAN remote endpoints and the controller address must be known in advance.

## 7. Mapping to the project specification

| Requirement | Where it is met |
|---|---|
| F1 — Central controller with REST API | `ryu-manager … ofctl_rest`, port 8080 |
| F2 — OpenFlow channel OVS ↔ Ryu | `set-controller tcp:…:6653`, checked by `testsdn.sh` (Bronze) |
| F3 — Dynamic rules without restart | `flowentry/add` / `delete_strict` (Gold) |
| F5 — Segmentation with VXLAN | VNI 100 overlay (Silver) |
| Scenario B — Block ICMP with an OpenFlow rule | DROP rule priority 200 |
| Scenario C — Overlay between two hosts | node1 ⇄ node2 through `vxlan0` |
| Deliverable — `docker-compose.yml` + `init-sdn.sh` | Repository root |
| Security — REST API restricted to admin addresses | `REST_BIND=127.0.0.1` by default |
| Quality — automation via scripts (Bash/Python) | `sdn` CLI (PowerShell + Bash), `fwctl.py`, `testsdn.sh` |
