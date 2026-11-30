#!/usr/bin/env python3
"""fwctl - dynamic SDN firewall on top of Ryu's ofctl_rest API.

Runs inside the ryu-controller container (Python 3.8, standard library only):
    docker exec ryu-controller python /tools/fwctl.py <command> [options]

Commands
    switches                         connected switches (DPIDs)
    block   PROTO [--src] [--dst] [--port] [--switch]   install a DROP rule
    unblock PROTO [--src] [--dst] [--port] [--switch]   remove that rule
    rules                            firewall rules on every switch (+ hit counters)
    flush                            remove every firewall rule
    flows   [--switch N]             full OpenFlow table(s)

PROTO is one of: icmp, tcp, udp, ip (= all IPv4 traffic).
--port only applies to tcp/udp (destination port).
--switch is a DPID (1, 2...) or "all" (default).

Every firewall rule is tagged with a cookie so it can be listed and flushed
without touching the flows learned by simple_switch_13.
"""
import argparse
import ipaddress
import json
import os
import sys
import urllib.error
import urllib.request

API = os.environ.get("RYU_API", "http://127.0.0.1:8080")
PRIORITY = int(os.environ.get("FW_PRIORITY", "200"))
COOKIE = 0x5D4F  # tag for rules created by this tool
PROTOS = {"icmp": 1, "tcp": 6, "udp": 17, "ip": None}


class ApiError(Exception):
    pass


def call(method, path, body=None):
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(API + path, data=data, method=method,
                                 headers={"Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=5) as resp:
            raw = resp.read().decode()
    except urllib.error.HTTPError as e:
        raise ApiError("Ryu API %s %s -> HTTP %s" % (method, path, e.code))
    except (urllib.error.URLError, OSError) as e:
        raise ApiError("Ryu API unreachable (%s). Is ryu-controller running?" % e)
    return json.loads(raw) if raw.strip() else None


def switches():
    return sorted(call("GET", "/stats/switches") or [])


def targets(opt):
    dpids = switches()
    if not dpids:
        raise ApiError("No switch connected to Ryu yet. Wait a few seconds or run: sdn status")
    if opt in (None, "all"):
        return dpids
    dpid = int(opt)
    if dpid not in dpids:
        raise ApiError("Switch %s is not connected (connected: %s)" % (dpid, dpids))
    return [dpid]


def ip_arg(value):
    if value is None:
        return None
    try:
        ipaddress.ip_network(value, strict=False)
    except ValueError:
        raise ApiError("Invalid IP or network: %s" % value)
    return value


def build_match(a):
    if a.port is not None and a.proto not in ("tcp", "udp"):
        raise ApiError("--port is only valid with tcp or udp")
    if a.port is not None and not 0 < a.port < 65536:
        raise ApiError("--port must be between 1 and 65535")
    match = {"dl_type": 2048}  # IPv4
    if PROTOS[a.proto] is not None:
        match["nw_proto"] = PROTOS[a.proto]
    if a.src:
        match["nw_src"] = ip_arg(a.src)
    if a.dst:
        match["nw_dst"] = ip_arg(a.dst)
    if a.port is not None:
        match["tp_dst"] = a.port
    return match


def describe(match):
    proto = {1: "icmp", 6: "tcp", 17: "udp"}.get(match.get("nw_proto"), "ip")
    parts = [proto]
    parts.append("from " + str(match.get("nw_src", "any")))
    parts.append("to " + str(match.get("nw_dst", "any")))
    if "tp_dst" in match:
        parts.append("port " + str(match["tp_dst"]))
    return " ".join(parts)


def cmd_switches(a):
    dpids = switches()
    print("Connected switches (DPID): %s" % (dpids or "none"))
    return 0 if dpids else 1


def cmd_block(a):
    match = build_match(a)
    for dpid in targets(a.switch):
        call("POST", "/stats/flowentry/add", {
            "dpid": dpid, "priority": PRIORITY, "cookie": COOKIE,
            "match": match, "actions": []})
        print("[BLOCKED]   switch %s : %s  (priority %s, action DROP)" % (dpid, describe(match), PRIORITY))
    return 0


def cmd_unblock(a):
    match = build_match(a)
    for dpid in targets(a.switch):
        call("POST", "/stats/flowentry/delete_strict", {
            "dpid": dpid, "priority": PRIORITY, "match": match})
        print("[UNBLOCKED] switch %s : %s" % (dpid, describe(match)))
    return 0


def fw_rules(dpid):
    flows = (call("GET", "/stats/flow/%s" % dpid) or {}).get(str(dpid), [])
    return [f for f in flows if f.get("cookie") == COOKIE]


def cmd_rules(a):
    total = 0
    for dpid in targets(a.switch):
        for f in fw_rules(dpid):
            total += 1
            print("switch %-3s prio %-4s DROP %-45s hits=%s" % (
                dpid, f.get("priority"), describe(f.get("match", {})), f.get("packet_count", 0)))
    if not total:
        print("No firewall rule installed - all traffic is allowed.")
    return 0


def cmd_flush(a):
    for dpid in targets(a.switch):
        n = len(fw_rules(dpid))
        call("POST", "/stats/flowentry/delete", {
            "dpid": dpid, "cookie": COOKIE, "cookie_mask": 0xFFFFFFFFFFFFFFFF,
            "table_id": 0, "match": {}})
        print("switch %s : %d firewall rule(s) removed" % (dpid, n))
    return 0


def cmd_flows(a):
    for dpid in targets(a.switch):
        flows = (call("GET", "/stats/flow/%s" % dpid) or {}).get(str(dpid), [])
        print("=== switch %s : %d flow(s) ===" % (dpid, len(flows)))
        for f in sorted(flows, key=lambda x: -x.get("priority", 0)):
            tag = " [firewall]" if f.get("cookie") == COOKIE else ""
            print("  prio %-4s match=%s actions=%s packets=%s%s" % (
                f.get("priority"), json.dumps(f.get("match", {}), sort_keys=True),
                f.get("actions") or ["DROP"], f.get("packet_count", 0), tag))
    return 0


def parser():
    p = argparse.ArgumentParser(prog="fwctl", description="Dynamic SDN firewall (Ryu ofctl_rest)")
    sub = p.add_subparsers(dest="cmd")
    sub.required = True
    sub.add_parser("switches").set_defaults(func=cmd_switches)
    for name, func in (("block", cmd_block), ("unblock", cmd_unblock)):
        s = sub.add_parser(name)
        s.add_argument("proto", choices=sorted(PROTOS))
        s.add_argument("--src", help="source IP or network (e.g. 10.0.0.1 or 10.0.0.0/24)")
        s.add_argument("--dst", help="destination IP or network")
        s.add_argument("--port", type=int, help="destination port (tcp/udp only)")
        s.add_argument("--switch", default="all", help="DPID or 'all' (default)")
        s.set_defaults(func=func)
    for name, func in (("rules", cmd_rules), ("flush", cmd_flush), ("flows", cmd_flows)):
        s = sub.add_parser(name)
        s.add_argument("--switch", default="all", help="DPID or 'all' (default)")
        s.set_defaults(func=func)
    return p


def main(argv=None):
    args = parser().parse_args(argv)
    try:
        return args.func(args)
    except ApiError as e:
        print("ERROR: %s" % e, file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
