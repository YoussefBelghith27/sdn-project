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
    A["Admin<br/>sdn CLI · fwctl.py · .bat"] -->|"REST :8080"| R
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

## Quick start (one command)

**Requirements:** Docker Desktop (Windows/macOS, WSL2 backend) or Docker Engine + Compose v2 (Linux). The nodes run `privileged` because they create OVS bridges and VXLAN interfaces.

```powershell
git clone https://github.com/YoussefBelghith27/sdn-project.git
cd sdn-project

.\sdn setup      # Windows (PowerShell or cmd)
bash sdn.sh setup   # Linux / macOS / Git Bash
```

`setup` checks that Docker is running, creates `.env` from `.env.example`, builds and starts the 3 containers, then **waits until both switches are connected to Ryu and the ping crosses the VXLAN tunnel**. Then:

```powershell
.\sdn test       # Bronze / Silver / Gold validation (exit code 0 = everything passed)
.\sdn status     # containers, OpenFlow connections, tunnel, firewall rules
```

---

## The `sdn` command

Same commands on Windows (`.\sdn …`, through `sdn.cmd` → `tools/sdn-cli.ps1`) and Linux/macOS (`bash sdn.sh …`).

| Group | Command | What it does |
|---|---|---|
| Lifecycle | `setup` | Prerequisites → `.env` → build → start → wait for OpenFlow + VXLAN |
| | `up` / `down` | Start / stop the containers |
| | `reset` | Remove firewall rules, rebuild and recreate (applies `.env` changes) |
| | `clean [--yes]` | Delete containers, network and local images (keeps `.env` and captures) |
| | `config` | Show the active configuration |
| Checks | `status` | Health report: containers, `is_connected`, `vxlan0`, ping, rules |
| | `test` | Bronze / Silver / Gold validation, leaves the network clean |
| | `ping [node1\|node2]` | Continuous ping through the tunnel (demo terminal 1) |
| Firewall | `block PROTO [--src IP] [--dst IP] [--port N] [--switch DPID\|all]` | Push a DROP rule to OVS through the Ryu REST API |
| | `unblock PROTO [same options]` | Remove exactly that rule |
| | `rules` | List firewall rules with hit counters |
| | `flush` | Remove every firewall rule (learned L2 flows are kept) |
| | `flows [--switch N]` | Full OpenFlow table |
| Diagnostic | `logs [service]` | Last 100 log lines |
| | `capture vxlan\|openflow [seconds]` | Save a `.pcap` in `captures/` for Wireshark |

`PROTO` = `icmp`, `tcp`, `udp` or `ip` (all IPv4 traffic). IPs accept networks (`10.0.0.0/24`).

```powershell
.\sdn block icmp --src 10.0.0.1 --dst 10.0.0.2    # classic demo: stop the ping
.\sdn block tcp --dst 10.0.0.2 --port 22          # block SSH towards node2 on every switch
.\sdn block ip --switch 1                         # isolate node1 completely
.\sdn rules                                       # what is blocked, and how many packets hit each rule
.\sdn flush                                       # back to an open network
```

Firewall logic lives in **[`tools/fwctl.py`](tools/fwctl.py)**, baked into the controller image and called with `docker exec ryu-controller python /tools/fwctl.py …`. It tags every rule with an OpenFlow **cookie** (`0x5D4F`), so `rules` and `flush` only touch firewall rules, never the flows learned by `simple_switch_13`.

---

## Configuration (`.env`)

Every parameter lives in one file. `setup` creates `.env` from [`.env.example`](.env.example); `docker-compose.yml` has the same values as defaults, so the lab also runs without it.

| Variable | Default | Used for |
|---|---|---|
| `SDN_SUBNET` | `172.33.0.0/24` | Docker underlay network |
| `RYU_IP`, `NODE1_IP`, `NODE2_IP` | `.10`, `.11`, `.12` | Controller and VXLAN endpoints |
| `NODE1_OVERLAY_IP`, `NODE2_OVERLAY_IP`, `OVERLAY_PREFIX` | `10.0.0.1`, `10.0.0.2`, `24` | Addresses inside the tunnel |
| `VXLAN_VNI`, `VXLAN_PORT`, `OVERLAY_MTU` | `100`, `4789`, `1450` | VXLAN tunnel |
| `REST_BIND`, `REST_PORT` | `127.0.0.1`, `8080` | Ryu REST API on your PC (local only by default) |
| `OPENFLOW_PORT` | `6653` | OpenFlow port published on your PC |
| `FW_PRIORITY` | `200` | Priority of firewall rules (> 1 = learned flows) |

After editing `.env`: `.\sdn reset`.

---

## Live demo (two terminals)

| | Windows | Linux / macOS |
|---|---|---|
| Launch both | `scripts\windows\demo-start.bat` | — |
| Terminal 1 — continuous ping | `.\sdn ping` | `bash sdn.sh ping` |
| Terminal 2 — firewall menu | `scripts\windows\demo-firewall.bat` | `bash scripts/linux/demo.sh menu` |

The menu blocks/unblocks ICMP, blocks any TCP/UDP port, isolates the nodes, shows the rules and the OpenFlow table, and flushes everything. Scenario with expected output: **[docs/demo.md](docs/demo.md)**.

---

## Validation levels (`sdn test`)

| Level | What is checked | Proof |
|---|---|---|
| 🥉 **Bronze** | Both OVS switches connected to Ryu over OpenFlow 1.3; REST API up | `ovs-vsctl show` → `is_connected: true`; `GET /stats/switches` → `[1, 2]` |
| 🥈 **Silver** | VXLAN tunnel attached on both bridges; end-to-end ping | `ping 10.0.0.2` from node1 succeeds through VNI 100 |
| 🥇 **Gold** | Dynamic firewall via REST | DROP rule installed → ping blocked live → rule removed → ping back |

---

## What happens under the hood (REST API)

```bash
# Block ICMP 10.0.0.1 -> 10.0.0.2 on switch DPID 1 (empty actions = DROP)
curl -X POST http://127.0.0.1:8080/stats/flowentry/add -d '{
  "dpid": 1, "priority": 200, "cookie": 23887,
  "match": {"dl_type": 2048, "nw_src": "10.0.0.1", "nw_dst": "10.0.0.2", "nw_proto": 1},
  "actions": []
}'

# Unblock: delete exactly that rule
curl -X POST http://127.0.0.1:8080/stats/flowentry/delete_strict -d '{
  "dpid": 1, "priority": 200,
  "match": {"dl_type": 2048, "nw_src": "10.0.0.1", "nw_dst": "10.0.0.2", "nw_proto": 1}
}'
```

`dl_type 2048` = 0x0800 (IPv4), `nw_proto 1` = ICMP. Priority 200 beats the flows learned by `simple_switch_13` (priority 1) and the table-miss rule (priority 0), so **only the matched traffic** is dropped — surgical filtering. Details: **[docs/openflow-and-firewall.md](docs/openflow-and-firewall.md)**.

Raw commands if you prefer: `docker exec node1 ovs-vsctl show`, `docker exec node1 ovs-ofctl -O OpenFlow13 dump-flows br-int`, `docker logs -f ryu-controller`. Packet analysis with Wireshark: **[docs/wireshark.md](docs/wireshark.md)**.

---

## Repository layout

```
sdn-project/
├── sdn.cmd                   # Windows entry point:  .\sdn <command>
├── sdn.sh                    # Linux / macOS / Git Bash entry point: bash sdn.sh <command>
├── .env.example              # All parameters (IPs, VNI, ports, firewall priority)
├── docker-compose.yml        # 3 services on network sdn-net, values read from .env
├── Dockerfile.ryu            # Controller image: Python 3.8 + Ryu 4.34 (pinned deps) + fwctl
├── Dockerfile.node           # Node image: Ubuntu 22.04 + Open vSwitch + net tools
├── init-sdn.sh               # Node boot script: OVS, br-int, DPID, VXLAN, IP, controller (9 steps)
├── testsdn.sh                # Bronze / Silver / Gold test suite
├── tools/
│   ├── sdn-cli.ps1           # Windows CLI (called by sdn.cmd)
│   └── fwctl.py              # Firewall CLI over the Ryu REST API (runs in the controller)
├── scripts/
│   ├── windows/              # demo-start.bat, demo-ping.bat, demo-firewall.bat (menu)
│   └── linux/                # demo.sh (2-terminal demo), firewall.sh (legacy wrapper)
└── docs/
    ├── architecture.md       # Components, addressing, boot sequence, design choices
    ├── openflow-and-firewall.md
    ├── demo.md               # Demo scenario + expected results
    ├── wireshark.md          # Capturing OpenFlow & VXLAN
    └── images/architecture.svg
```

---

## Issues fixed during development

| # | File | Problem | Fix |
|---|---|---|---|
| 1 | `init-sdn.sh` | `datapath_type=netdev` requires DPDK (not installed) | Removed — OVS uses the kernel `system` datapath |
| 2 | `docker-compose.yml` | REST port mapped `8081:8080` while scripts call `localhost:8080` | Mapped `8080:8080` |
| 3 | `Dockerfile.ryu` | `setuptools==44.0.0` breaks Ryu 4.34 install | Pinned `setuptools==58.2.0`, `eventlet==0.30.2` |
| 4 | `init-sdn.sh` | IPv6 multicast (33:33:xx) flooding the controller with Packet-In | IPv6 disabled at node boot |
| 5 | `testsdn.sh` | Test left the DROP rule installed, breaking the next demo | Test now blocks, verifies, then unblocks |
| 6 | `docker-compose.yml` | Unauthenticated REST API published on all interfaces | Bound to `127.0.0.1` by default (`REST_BIND`) |

---

## Security notes (lab vs. production)

This is a lab environment. In production you would:
- **Encrypt OpenFlow** with TLS (`ssl:` controller target instead of `tcp:`).
- **Restrict the REST API**: it is unauthenticated. This lab binds it to `127.0.0.1` (`REST_BIND`); to expose it, put it behind an authenticated reverse proxy limited to admin IPs.
- **Monitor flow tables** regularly to detect unexpected rules.
- Avoid `privileged: true` where possible (use `cap_add: [NET_ADMIN]` + the host OVS kernel module).

## Roadmap

- Multi-tenancy: one VXLAN VNI per tenant (IaaS / "VPC" per user) with Incus instances.
- Desktop-as-a-Service access through Apache Guacamole.
- Dynamic QoS rules.

---

## Author

**Youssef Belghith** — RSI student, ISET Nabeul (Tunisia)
[LinkedIn](https://www.linkedin.com/in/youssef-belghith-/) · [GitHub](https://github.com/YoussefBelghith27)
