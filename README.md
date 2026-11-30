# Dynamic SDN Firewall — Ryu · Open vSwitch · VXLAN · Docker

> Block and unblock traffic **in real time, without restarting anything**, by pushing OpenFlow rules from a central SDN controller through a REST API.

![Docker](https://img.shields.io/badge/Docker-Compose-2496ED?logo=docker&logoColor=white)
![Ryu](https://img.shields.io/badge/Controller-Ryu%204.34-7c3aed)
![OVS](https://img.shields.io/badge/Switch-Open%20vSwitch-059669)
![OpenFlow](https://img.shields.io/badge/OpenFlow-1.3-0f172a)
![VXLAN](https://img.shields.io/badge/Overlay-VXLAN%20VNI%20100-c2410c)

Integration project (2nd year, RSI — ISET Nabeul, 2025/2026). The goal: build a small but complete **Software-Defined Network** where the *control plane* (Ryu) is separated from the *data plane* (Open vSwitch), connect two nodes through a **VXLAN overlay**, and turn the network into a programmable service — a **dynamic firewall** driven by HTTP calls.

---

## The idea in 30 seconds

In a traditional network every switch decides on its own. In SDN, switches only *forward*; a central **controller** decides and programs them.

1. `node1` pings `node2` continuously over a VXLAN tunnel — replies come back.
2. An admin sends **one HTTP request** to the Ryu REST API.
3. Ryu pushes an OpenFlow **DROP ICMP** rule (priority 200) into `node1`'s switch.
4. The ping stops **instantly**. Everything else (ARP, TCP, UDP) keeps working.
5. A second request deletes the rule → the ping resumes. No reboot, no CLI on the switch.

---

## Architecture

![Architecture](docs/images/architecture.svg)

```mermaid
flowchart TB
    A["Admin / scripts<br/>curl · firewall.sh · .bat"] -->|"REST :8080"| R
    subgraph NET["Docker network sdn-net — 172.33.0.0/24"]
        R["ryu-controller · 172.33.0.10<br/>simple_switch_13 + ofctl_rest"]
        subgraph N1["node1 · 172.33.0.11"]
            B1["OVS br-int · 10.0.0.1/24 · DPID 1"] --- V1["vxlan0 · VNI 100"]
        end
        subgraph N2["node2 · 172.33.0.12"]
            B2["OVS br-int · 10.0.0.2/24 · DPID 2"] --- V2["vxlan0 · VNI 100"]
        end
        R <-->|"OpenFlow 1.3 :6653"| B1
        R <-->|"OpenFlow 1.3 :6653"| B2
        V1 <-.->|"VXLAN UDP 4789"| V2
    end
```

| Plane | Component | Technology | Role |
|---|---|---|---|
| Northbound | REST API | Ryu `ofctl_rest` (port 8080) | Program flows over HTTP |
| Control | `ryu-controller` | Ryu 4.34 · Python 3.8 | L2 learning switch logic, receives Packet-In, sends Flow-Mod |
| Data | `node1`, `node2` | Open vSwitch on Ubuntu 22.04 | Bridge `br-int`, OpenFlow 1.3 only, `fail-mode secure` |
| Overlay | `vxlan0` | Linux VXLAN, VNI 100, UDP 4789 | Carries the 10.0.0.0/24 L2 segment over the 172.33.0.0/24 underlay |

| Container | Underlay IP (eth0) | Overlay IP (br-int) | DPID |
|---|---|---|---|
| ryu-controller | 172.33.0.10 | — | — |
| node1 | 172.33.0.11 | 10.0.0.1/24 | 1 |
| node2 | 172.33.0.12 | 10.0.0.2/24 | 2 |

Full explanation: **[docs/architecture.md](docs/architecture.md)**.

---

## Quick start

**Requirements:** Docker + Docker Compose v2 (Docker Desktop on Windows/macOS with WSL2, or Docker Engine on Linux). The nodes run `privileged` because they create OVS bridges and VXLAN interfaces.

```bash
git clone https://github.com/YoussefBelghith27/sdn-project.git
cd sdn-project

docker compose up --build -d     # build & start ryu-controller, node1, node2
docker compose ps                # 3 containers should be "running"
bash testsdn.sh                  # automated Bronze / Silver / Gold validation
```

### Live demo (two terminals)

| | Linux / macOS | Windows |
|---|---|---|
| Launch both | — | `scripts\windows\demo-start.bat` |
| Terminal 1 — continuous ping | `bash scripts/linux/demo.sh ping` | `scripts\windows\demo-ping.bat` |
| Terminal 2 — firewall menu | `bash scripts/linux/demo.sh menu` | `scripts\windows\demo-firewall.bat` |
| One-shot commands | `bash scripts/linux/firewall.sh block\|unblock\|flows\|switches` | — |

Step-by-step scenario with expected output: **[docs/demo.md](docs/demo.md)**.

---

## Validation levels (`testsdn.sh`)

| Level | What is checked | Proof |
|---|---|---|
| 🥉 **Bronze** | Both OVS switches connected to Ryu over OpenFlow 1.3; REST API up | `ovs-vsctl show` → `is_connected: true`; `GET /stats/switches` → `[1, 2]` |
| 🥈 **Silver** | VXLAN tunnel attached on both bridges; end-to-end ping | `ping 10.0.0.2` from node1 succeeds through VNI 100 |
| 🥇 **Gold** | Dynamic firewall via REST | `POST /stats/flowentry/add` with empty actions → ping blocked immediately |

> `testsdn.sh` leaves the DROP rule installed at the end (to show the blocked state). Restore with `bash scripts/linux/firewall.sh unblock`.

---

## The firewall rule (REST API)

```bash
# Block ICMP 10.0.0.1 -> 10.0.0.2 on switch DPID 1 (empty actions = DROP)
curl -X POST -H "Content-Type: application/json" http://localhost:8080/stats/flowentry/add -d '{
  "dpid": 1, "priority": 200,
  "match": {"dl_type": 2048, "nw_src": "10.0.0.1", "nw_dst": "10.0.0.2", "nw_proto": 1},
  "actions": []
}'

# Unblock: delete exactly that rule
curl -X POST -H "Content-Type: application/json" http://localhost:8080/stats/flowentry/delete_strict -d '{
  "dpid": 1, "priority": 200,
  "match": {"dl_type": 2048, "nw_src": "10.0.0.1", "nw_dst": "10.0.0.2", "nw_proto": 1}
}'
```

`dl_type 2048` = 0x0800 (IPv4), `nw_proto 1` = ICMP. Priority 200 beats the flows learned by `simple_switch_13` (priority 1) and the table-miss rule (priority 0), so **only ICMP** from node1 to node2 is dropped — surgical filtering. Details: **[docs/openflow-and-firewall.md](docs/openflow-and-firewall.md)**.

---

## Useful commands

```bash
docker logs -f ryu-controller                                   # controller logs (Packet-In, switch join)
docker exec node1 ovs-vsctl show                                # bridge, ports, controller status
docker exec node1 ovs-ofctl -O OpenFlow13 dump-flows br-int     # current flow table
curl http://localhost:8080/stats/flow/1                         # same table, via REST
docker exec node1 tcpdump -i eth0 -nn udp port 4789             # watch VXLAN-encapsulated packets
docker compose down                                             # stop everything
```

Packet capture and OpenFlow analysis with Wireshark: **[docs/wireshark.md](docs/wireshark.md)**.

---

## Repository layout

```
sdn-project/
├── docker-compose.yml        # 3 services on network sdn-net (172.33.0.0/24)
├── Dockerfile.ryu            # Controller image: Python 3.8 + Ryu 4.34 (pinned deps)
├── Dockerfile.node           # Node image: Ubuntu 22.04 + Open vSwitch + net tools
├── init-sdn.sh               # Node boot script: OVS, br-int, DPID, VXLAN, IP, controller (9 steps)
├── testsdn.sh                # Automated Bronze / Silver / Gold test suite
├── scripts/
│   ├── linux/                # firewall.sh (block/unblock/flows), demo.sh (2-terminal demo)
│   └── windows/              # demo-start.bat, demo-ping.bat, demo-firewall.bat
└── docs/
    ├── architecture.md       # Components, addressing, boot sequence, design choices
    ├── openflow-and-firewall.md
    ├── demo.md               # Demo scenario + expected results
    ├── wireshark.md          # Capturing OpenFlow & VXLAN
    ├── images/architecture.svg
    └── presentation/         # Project report (PDF, FR) and defense slides (PPTX, FR)
```

---

## Issues fixed during development

| # | File | Problem | Fix |
|---|---|---|---|
| 1 | `init-sdn.sh` | `datapath_type=netdev` requires DPDK (not installed) | Removed — OVS uses the kernel `system` datapath |
| 2 | `docker-compose.yml` | REST port mapped `8081:8080` while scripts call `localhost:8080` | Mapped `8080:8080` |
| 3 | `Dockerfile.ryu` | `setuptools==44.0.0` breaks Ryu 4.34 install | Pinned `setuptools==58.2.0`, `eventlet==0.30.2` |
| 4 | `init-sdn.sh` | IPv6 multicast (33:33:xx) flooding the controller with Packet-In | IPv6 disabled at node boot |

---

## Security notes (lab vs. production)

This is a lab environment. In production you would:
- **Encrypt OpenFlow** with TLS (`ssl:` controller target instead of `tcp:`).
- **Restrict the REST API**: it is unauthenticated and published on all interfaces — bind it to `127.0.0.1:8080:8080` or put it behind an authenticated reverse proxy limited to admin IPs.
- **Monitor flow tables** regularly to detect unexpected rules.
- Avoid `privileged: true` where possible (use `cap_add: [NET_ADMIN]` + the host OVS kernel module).

## Roadmap

- Firewall rules for TCP/UDP ports, applied on every switch.
- Multi-tenancy: one VXLAN VNI per tenant (IaaS / "VPC" per user) with Incus instances.
- Desktop-as-a-Service access through Apache Guacamole.
- Dynamic QoS rules.

---

## Author

**Youssef Belghith** — RSI student, ISET Nabeul (Tunisia)
[LinkedIn](https://www.linkedin.com/in/youssef-belghith-/) · [GitHub](https://github.com/YoussefBelghith27)
