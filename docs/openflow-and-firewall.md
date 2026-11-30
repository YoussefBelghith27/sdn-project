# OpenFlow and the dynamic firewall

## 1. OpenFlow 1.3 life cycle

| Phase | Messages | What happens |
|---|---|---|
| Negotiation | `OFPT_HELLO` ⇄ | Switch and controller agree on version 1.3 |
| Configuration | `FEATURES_REQUEST` → `FEATURES_REPLY` | Ryu learns the switch DPID and capabilities; `simple_switch_13` installs the **table-miss** rule |
| Keep-alive | `ECHO_REQUEST` ⇄ `ECHO_REPLY` | Detects a lost controller |
| Reactive forwarding | `PACKET_IN` → `FLOW_MOD` / `PACKET_OUT` | Unknown packet goes to Ryu, Ryu decides and installs a flow |
| Northbound change | REST → `FLOW_MOD` | Our firewall rules |

## 2. A flow entry = match + priority + actions

```
priority=200, icmp, nw_src=10.0.0.1, nw_dst=10.0.0.2   actions=drop
```

- **Match** — which packets (here IPv4 `dl_type=0x0800` + `nw_proto=1` ICMP + source/destination).
- **Priority** — the highest matching entry wins.
- **Actions** — forward, flood, send to controller… An **empty action list means DROP**.

## 3. Flow table of `node1` (`br-int`, DPID 1)

Inspect with `docker exec node1 ovs-ofctl -O OpenFlow13 dump-flows br-int`.

**Before blocking** (after a first ping):

| Priority | Match | Actions | Installed by |
|---|---|---|---|
| 1 | `in_port=LOCAL, dl_src=<mac node1>, dl_dst=<mac node2>` | `output:vxlan0` | `simple_switch_13` (learned) |
| 1 | `in_port=vxlan0, dl_src=<mac node2>, dl_dst=<mac node1>` | `output:LOCAL` | `simple_switch_13` (learned) |
| 0 | *(any)* | `CONTROLLER:65535` | `simple_switch_13` (table-miss) |

**After `block`:**

| Priority | Match | Actions | Installed by |
|---|---|---|---|
| **200** | `icmp, nw_src=10.0.0.1, nw_dst=10.0.0.2` | **drop** | **REST API** |
| 1 | learned L2 flows | output | `simple_switch_13` |
| 0 | *(any)* | `CONTROLLER` | `simple_switch_13` |

ICMP echo requests from node1 match priority 200 first and are discarded inside node1's switch — they never reach the tunnel. ARP, TCP and UDP don't match that rule and continue to use the priority 1 flows. Deleting the entry (`delete_strict` with the same match **and** priority) restores the ping immediately.

## 4. REST endpoints used (Ryu `ofctl_rest`)

| Method | Endpoint | Use in this project |
|---|---|---|
| GET | `/stats/switches` | List connected DPIDs → `[1, 2]` (Bronze test) |
| GET | `/stats/flow/<dpid>` | Read a switch's flow table |
| POST | `/stats/flowentry/add` | Install the DROP ICMP rule |
| POST | `/stats/flowentry/delete_strict` | Remove exactly that rule (match + priority) |
| POST | `/stats/flowentry/delete` | Remove all entries matching (any priority) |

Field reference used in the JSON body:

| Field | Value | Meaning |
|---|---|---|
| `dpid` | 1 | Target switch (node1) |
| `priority` | 200 | Higher than learned flows (1) and table-miss (0) |
| `dl_type` | 2048 | EtherType 0x0800 = IPv4 (required before any `nw_*` field) |
| `nw_proto` | 1 | ICMP |
| `nw_src` / `nw_dst` | 10.0.0.1 / 10.0.0.2 | Overlay addresses |
| `actions` | `[]` | Drop |

## 5. The `sdn` firewall commands

`sdn block/unblock/rules/flush/flows` call [`tools/fwctl.py`](../tools/fwctl.py) inside the controller container, which builds these JSON bodies for you:

| Command | REST call | Match / body |
|---|---|---|
| `sdn block icmp --src 10.0.0.1 --dst 10.0.0.2` | `POST /stats/flowentry/add` (every switch) | `dl_type 2048, nw_proto 1, nw_src, nw_dst`, `actions: []`, `cookie 0x5D4F` |
| `sdn block tcp --dst 10.0.0.2 --port 22` | `POST /stats/flowentry/add` | `nw_proto 6, nw_dst, tp_dst 22` (Ryu converts `tp_dst` to `tcp_dst`) |
| `sdn block ip --switch 1` | `POST /stats/flowentry/add` on DPID 1 | `dl_type 2048` only → all IPv4 |
| `sdn unblock …` | `POST /stats/flowentry/delete_strict` | same match + priority |
| `sdn rules` | `GET /stats/flow/<dpid>` | keeps entries whose `cookie` = `0x5D4F`, shows `packet_count` |
| `sdn flush` | `POST /stats/flowentry/delete` | `cookie 0x5D4F`, `cookie_mask 0xFFFFFFFFFFFFFFFF` → only firewall rules are deleted |

The **cookie** is what makes `flush` safe: an OpenFlow `DELETE` with a cookie mask removes only the entries carrying that cookie, so the table-miss rule and the MAC-learning flows of `simple_switch_13` stay in place.

Equivalent raw call for the SSH example:

```bash
curl -X POST http://127.0.0.1:8080/stats/flowentry/add -d '{
  "dpid": 1, "priority": 200, "cookie": 23887,
  "match": {"dl_type": 2048, "nw_dst": "10.0.0.2", "nw_proto": 6, "tp_dst": 22},
  "actions": []}'
```
