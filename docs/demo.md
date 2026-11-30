# Demo scenario

Commands are shown for Windows (`.\sdn …`). On Linux/macOS use `bash sdn.sh …` — same arguments.

## 0. Start the lab

```powershell
.\sdn setup        # build, start, wait for OpenFlow + VXLAN
.\sdn status       # optional health report
```

## 1. Automated validation

```powershell
.\sdn test
```

Expected end of output (Windows):

```
=== RESULT ===
[OK] Bronze, Silver and Gold levels validated
```

The test blocks ICMP, checks the ping really stops and the rule is in the OVS table, then unblocks and checks the ping comes back — the network is left clean.

## 2. Live two-terminal demo

Windows: double-click `scripts\windows\demo-start.bat` — it flushes the firewall and opens both terminals.
Linux/macOS: `bash sdn.sh ping` in terminal 1, `bash scripts/linux/demo.sh menu` in terminal 2.

| Step | Terminal 2 (firewall menu / command) | Terminal 1 (`ping 10.0.0.2` from node1) |
|---|---|---|
| 1 | — | `64 bytes from 10.0.0.2: icmp_seq=… ttl=64 time=…` |
| 2 | **[1] Block ping** = `sdn block icmp` | Replies stop instantly |
| 3 | **[5] Rules** = `sdn rules` | `DROP icmp from any to any  hits=…` — the counter grows with each blocked ping |
| 4 | **[2] Unblock ping** = `sdn unblock icmp` | Replies come back |
| 5 | **[3] Block a port** → `tcp`, `22` = `sdn block tcp --port 22` | Ping keeps working: only SSH is filtered |
| 6 | **[4] Isolate** = `sdn block ip` | Ping stops: no IPv4 at all between the nodes |
| 7 | **[7] Flush** = `sdn flush` | Everything back to normal |

## 3. What to point out during a presentation

- The switches were never touched directly: one REST call changed the behaviour of the network.
- Filtering is surgical: blocking TCP 22 does not stop the ping; ARP keeps working even when ICMP is blocked.
- `sdn rules` shows **hit counters** read from the switches: proof that packets are dropped in the data plane.
- With `fail-mode secure`, stopping the controller (`docker stop ryu-controller`) stops new flows — the network really depends on the control plane.
- The ping crosses a VXLAN tunnel: `.\sdn capture vxlan` then open the `.pcap` in Wireshark (filter `vxlan`).

## 4. Reset

```powershell
.\sdn flush        # remove rules only
.\sdn reset        # rebuild + restart (after editing .env)
.\sdn down         # stop the lab
```
