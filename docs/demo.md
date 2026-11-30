# Demo scenario

## 0. Start the lab

```bash
docker compose up --build -d
docker compose ps            # ryu-controller, node1, node2 → running
docker logs node1 | tail     # "=== Noeud prêt ===" + is_connected: true
```

## 1. Automated validation

```bash
bash testsdn.sh
```

Expected end of output:

```
✓ Bronze : OVS ↔️ Ryu via OpenFlow
✓ Argent : Tunnel VXLAN kernel (10.0.0.1 ↔️ 10.0.0.2 sur 172.33.0.0/24)
✓ Or     : Firewall SDN dynamique via API REST ofctl_rest
```

The script leaves the DROP rule in place → run `bash scripts/linux/firewall.sh unblock` before the live demo.

## 2. Live two-terminal demo

| Step | Terminal 2 (control) | Terminal 1 (`ping 10.0.0.2` from node1) |
|---|---|---|
| 1 | — | `64 bytes from 10.0.0.2: icmp_seq=… ttl=64 time=…` |
| 2 | **Block** → `firewall.sh block` / menu `[1]` | Replies stop instantly (sequence numbers keep increasing on the sender, no answers) |
| 3 | **Show flows** → `firewall.sh flows` / menu `[3]` | `priority=200,icmp,nw_src=10.0.0.1,nw_dst=10.0.0.2 actions=drop` is present |
| 4 | **Unblock** → `firewall.sh unblock` / menu `[2]` | Replies come back |

Windows: double-click `scripts\windows\demo-start.bat` — it resets the firewall and opens both terminals.
Linux/macOS: run `bash scripts/linux/demo.sh ping` and `bash scripts/linux/demo.sh menu` in two terminals.

## 3. What to point out during a presentation

- The switch was never touched directly: one HTTP request changed the behaviour of the network.
- Only ICMP is filtered: ARP still resolves (`docker exec node1 ip neigh show dev br-int`) and TCP/UDP traffic still flows.
- Turning off the controller (`docker stop ryu-controller`) with `fail-mode secure` stops new flows: the network really depends on the control plane.
- The ping crosses a VXLAN tunnel: `docker exec node1 tcpdump -i eth0 -nn udp port 4789` shows UDP 4789 packets between 172.33.0.11 and 172.33.0.12.

## 4. Reset

```bash
bash scripts/linux/firewall.sh unblock
docker compose down
```
