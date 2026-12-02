#!/usr/bin/env python3
"""Generate the srv6-mesh lab configs (SHARED AUTHORITATIVE DESIGN, implemented exactly).

Lab: srv6-mesh  (containerlab)
  - s1..s5    : kind sonic-vs, image docker-sonic-vs:latest   (SONiC, FRR via vtysh)
  - edge1..3  : kind linux,    image frrouting/frr:latest      (FRR IS-IS SRv6 / BGP)
  - full mesh among s1..s5 (10 links) + dual-homed edges (6 links)
  - addressing: 2001:db8::/32 doc space; mgmt = clab default 172.20.20.0/24

Outputs under ./configs/:
  s1..s5/frr.conf, s1..s5/config_db.json, edge1..3/frr.conf, edge1..3/seg6-routes.sh

Run:  python3 gen-configs.py     (from . (the lab directory))
"""
import json
import os

BASE = os.path.dirname(os.path.abspath(__file__))
CFG = os.path.join(BASE, "configs")

SONIC = [1, 2, 3, 4, 5]
EDGES = [1, 2, 3]


# ---------------------------------------------------------------- addressing
def nn_sonic(n):   return f"{n:02d}"            # locator NN: 01..05
def nn_edge(e):    return f"{10 + e}"            # locator NN: 11,12,13
def lb6_sonic(n):  return f"2001:db8:lb::{n}/128"
def lb6_edge(e):   return f"2001:db8:lb:{10 + e}::1/128"
def rid_sonic(n):  return f"10.255.0.{n}"
def rid_edge(e):   return f"10.255.0.{10 + e}"
def locator(nn):   return f"2001:db8:100:{nn}::/64"
def sid(nn):       return f"2001:db8:100:{nn}::1"          # End(uN) SID
def isis_net(last): return f"49.0000.0000.0000.{last:04d}.00"


nodes = {}
for n in SONIC:
    nodes[f"s{n}"] = dict(kind="sonic", num=n, nn=nn_sonic(n), lb6=lb6_sonic(n),
                         rid=rid_sonic(n), net=isis_net(n),
                         loc=locator(nn_sonic(n)), sid=sid(nn_sonic(n)))
for e in EDGES:
    nodes[f"edge{e}"] = dict(kind="edge", num=e, nn=nn_edge(e), lb6=lb6_edge(e),
                             rid=rid_edge(e), net=isis_net(10 + e),
                             loc=locator(nn_edge(e)), sid=sid(nn_edge(e)),
                             lan=f"2001:db8:lan:{e}::/64",
                             lan_addr=f"2001:db8:lan:{e}::1")

# ---------------------------------------------------------------- links
# Full mesh among s1..s5. Design lists each pair as "sX:ethK-sY:eth1"; the sY-side
# eth1 is a placeholder (it would collide), so sY-side ports are numbered by order
# of first appearance -> the (x_eth, y_eth) values below. Node pairs and addresses
# are exactly per design.
MESH = [  # (x, y, x_eth, y_eth)   x < y
    (1, 2, 1, 1), (1, 3, 2, 1), (1, 4, 3, 1), (1, 5, 4, 1),
    (2, 3, 2, 4), (2, 4, 3, 3), (2, 5, 4, 2),
    (3, 4, 2, 4), (3, 5, 3, 3),
    (4, 5, 2, 4),
]

# Edge links: (edge, edge_eth, sonic, sonic_eth, prefix)  SONiC side ::1, edge side ::2
EDGE_LINKS = [
    (1, 1, 1, 5, "2001:db8:20:11::/64"),   # s1-edge1
    (1, 2, 2, 5, "2001:db8:20:21::/64"),   # s2-edge1
    (2, 1, 3, 5, "2001:db8:20:32::/64"),   # s3-edge2
    (2, 2, 4, 5, "2001:db8:20:42::/64"),   # s4-edge2
    (3, 1, 5, 5, "2001:db8:20:53::/64"),   # s5-edge3
    (3, 2, 1, 6, "2001:db8:20:13::/64"),   # s1-edge3
]


def mesh_pfx(x, y):
    return f"2001:db8:10:{x}{y}::/64"


# per-node interface map: name -> {eth: (peer_desc, prefix, local_addr)}
ifaces = {name: {} for name in nodes}
for (x, y, xe, ye) in MESH:
    p = mesh_pfx(x, y)
    base = p.split("/")[0]
    ifaces[f"s{x}"][xe] = (f"s{y}:eth{ye}", p, base + "1/64")   # sX side = ::1
    ifaces[f"s{y}"][ye] = (f"s{x}:eth{xe}", p, base + "2/64")   # sY side = ::2
for (e, ee, s, se, p) in EDGE_LINKS:
    base = p.split("/")[0]
    ifaces[f"s{s}"][se] = (f"edge{e}:eth{ee}", p, base + "1/64")  # SONiC side ::1
    ifaces[f"edge{e}"][ee] = (f"s{s}:eth{se}", p, base + "2/64")  # edge side  ::2
# NOTE: edge LAN prefixes are NOT on a physical eth - an unlinked clab endpoint
# (e.g. edge eth3) does not exist in the container. Per ADDRESS-PLAN.md section 8
# the LAN address is placed on Loopback0 (secondary), advertised into BGP.


def eth_name(eth, kind):
    """clab ethN -> in-container name: sonic-vs Ethernet((N-1)*4), linux ethN."""
    return f"Ethernet{(eth - 1) * 4}" if kind == "sonic" else f"eth{eth}"


def bgp_peers(self_name):
    """Full iBGP mesh: the other 7 nodes' Loopback0 IPv6 addresses."""
    return [(nodes[n]["lb6"], n) for n in nodes if n != self_name]


# ---------------------------------------------------------------- FRR config
def frr_conf(name):
    nd = nodes[name]
    sonic = nd["kind"] == "sonic"
    L = []
    a = L.append
    a("! " + "=" * 74)
    a(f"! frr.conf - {name} ({'SONiC sonic-vs' if sonic else 'linux FRR'} node, container clab-srv6-mesh-{name})")
    a("! Lab srv6-mesh | IS-IS level-2 IPv6 + SRv6 underlay | iBGP AS 65000 IPv6 unicast + SRv6 overlay")
    a(f"! Loopback0 : {nd['lb6']}  +  {nd['rid']}/32 (router-id)")
    a(f"! SRv6 locator LOC : {nd['loc']}    End(uN) SID : {nd['sid']}/128")
    a(f"! IS-IS NET : {nd['net']}")
    a("! Apply: docker cp this file to the container and 'vtysh -f' it, or place it at")
    a("! /etc/frr/frr.conf and restart FRR - see DEVICE-CONFIG.md for the full procedure.")
    a("! " + "=" * 74)
    a("frr defaults traditional")
    a("!")
    a(f"hostname {name}")
    a("!")
    a("! ---- SRv6: locator + static End(uN) SID ---------------------------------")
    a("segment-routing srv6")
    a(" locator LOC")
    a(f"  prefix {nd['loc']}")
    a(" !")
    a(" ! Static End(uN) SID - FRR >= 8.1 'static-sids' syntax. If the bundled FRR")
    a(" ! rejects it, use the per-locator form instead:")
    a(" !   locator LOC")
    a(f" !    prefix {nd['loc']}")
    a(f" !    sid {nd['sid']} behavior end")
    a(" static-sids")
    a(f"  sid {nd['sid']}")
    a("   locator LOC")
    a("   behavior end")
    a(f" ! optional End.DT6 (VPNv6) SID - uncomment if needed:")
    a(f" ! sid {nd['sid'][:-1]}2")
    a(" !  locator LOC")
    a(" !  behavior end.dt6")
    a("!")
    a("! ---- IS-IS level-2 underlay (IPv6-only, SRv6 enabled) --------------------")
    a("router isis 1")
    a(" is-type level-2")
    a(f" net {nd['net']}")
    a(" metric-style wide")
    a(" log-adjacency-changes")
    a(" passive-interface Loopback0")
    a("!")
    a("interface Loopback0")
    a(f" ip address {nd['rid']}/32")
    a(f" ipv6 address {nd['lb6']}")
    if not sonic:
        a(f" ! LAN prefix {nd['lan']} (edge address ::1), advertised into BGP below;")
        a(" ! kept on Loopback0 so no extra (unlinked) interface is needed")
        a(f" ipv6 address {nd['lan_addr']}/64")
    a(" ip router isis 1")
    a(" ipv6 router isis 1")
    a("!")
    for eth in sorted(ifaces[name]):
        peer, p, addr = ifaces[name][eth]
        a(f"interface {eth_name(eth, nd['kind'])}")
        a(f" description {peer} link {p}")
        a(f" ipv6 address {addr}")
        a(" ip router isis 1")
        a(" ipv6 router isis 1")
        a(" isis network point-to-point")
        a("!")
    a("! ---- iBGP overlay: AS 65000, AFI/SAFI 2/1 (ipv6 unicast), full mesh -----")
    a("router bgp 65000")
    a(f" bgp router-id {nd['rid']}")
    a(" no bgp ebgp-requires-policy")
    a(" bgp log-neighbor-changes")
    for lb, peer in bgp_peers(name):
        lbc = lb.split("/")[0]  # bare address for FRR neighbor commands
        a(f" ! peer {peer} loopback {lb}")
        a(f" neighbor {lbc} remote-as 65000")
        a(f" neighbor {lbc} update-source Loopback0")
    a(" !")
    a(" address-family ipv6 unicast")
    if not sonic:
        a(f"  network {nd['lan']}")
    for lb, peer in bgp_peers(name):
        lbc = lb.split("/")[0]
        a(f"  neighbor {lbc} activate")
        a(f"  neighbor {lbc} next-hop-self")
        a(f"  neighbor {lbc} encapsulation srv6")
    a(" exit-address-family")
    a("!")
    a("line vty")
    a("!")
    a("end")
    return "\n".join(L) + "\n"


# ------------------------------------------------------------ config_db.json
def config_db(name):
    nd = nodes[name]
    doc = {
        "_comment": [
            f"Minimal CONFIG_DB snippet for {name} (sonic-vs, lab srv6-mesh).",
            "LOOPBACK_INTERFACE / INTERFACE keys use the 'Name|addr/prefix' form;",
            "inside sonic-vs clab ethN maps to Ethernet((N-1)*4) (eth1=Ethernet0,",
            "eth2=Ethernet4, eth3=Ethernet8, eth4=Ethernet12, eth5=Ethernet16,",
            "eth6=Ethernet20).",
            "NOTE (FRR-direct vs config_db): in this lab the routing protocols are",
            "driven directly in FRR via configs/<node>/frr.conf + vtysh (IS-IS SRv6 and",
            "BGP SRv6 encapsulation have no CONFIG_DB equivalent). The BGP_NEIGHBOR",
            "table below is OPTIONAL: it lets bgpcfgd render plain iBGP from CONFIG_DB;",
            "if you 'config load/reload' this file, vtysh-only BGP details (update-source,",
            "next-hop-self, encapsulation srv6) are re-applied from frr.conf. Do not mix",
            "both for the same neighbor without keeping them consistent.",
        ],
        "DEVICE_METADATA": {"localhost": {"hostname": name, "bgp_asn": "65000"}},
        "LOOPBACK_INTERFACE": {
            f"Loopback0|{nd['rid']}/32": {},
            f"Loopback0|{nd['lb6']}": {},
        },
        "INTERFACE": {},
        "BGP_NEIGHBOR": {},
    }
    for eth in sorted(ifaces[name]):
        peer, p, addr = ifaces[name][eth]
        doc["INTERFACE"][f"{eth_name(eth, 'sonic')}|{addr}"] = {"description": f"to {peer} link {p}"}
    for lb, peer in bgp_peers(name):
        doc["BGP_NEIGHBOR"][lb.split("/")[0]] = {"asn": "65000", "name": peer}
    return json.dumps(doc, indent=2) + "\n"


# ------------------------------------------------------------- seg6 routes
# (dst, [segment NNs], dev, comment) - SIDs are End(uN) 2001:db8:100:<NN>::1
SEG6 = {
    "edge1": [
        ("2001:db8:lan:3::/64", ["02", "05", "13"], "eth2",
         "edge1 -> edge3 LAN via s2, s5 (design example)"),
        ("2001:db8:lan:2::/64", ["03", "04", "12"], "eth1",
         "edge1 -> edge2 LAN via s3, s4 (design example)"),
        ("2001:db8:lb:12::1/128", ["04", "12"], "eth1",
         "edge1 -> edge2 loopback via s4"),
        ("2001:db8:lb:13::1/128", ["05", "13"], "eth2",
         "edge1 -> edge3 loopback via s5"),
    ],
    "edge2": [
        ("2001:db8:lan:1::/64", ["03", "01", "11"], "eth1",
         "edge2 -> edge1 LAN via s3, s1"),
        ("2001:db8:lan:3::/64", ["04", "05", "13"], "eth2",
         "edge2 -> edge3 LAN via s4, s5"),
        ("2001:db8:lb:11::1/128", ["03", "11"], "eth1",
         "edge2 -> edge1 loopback via s3"),
        ("2001:db8:lb:13::1/128", ["04", "13"], "eth2",
         "edge2 -> edge3 loopback via s4"),
    ],
    "edge3": [
        ("2001:db8:lan:1::/64", ["05", "02", "11"], "eth1",
         "edge3 -> edge1 LAN via s5, s2"),
        ("2001:db8:lan:2::/64", ["01", "03", "12"], "eth2",
         "edge3 -> edge2 LAN via s1, s3"),
        ("2001:db8:lb:11::1/128", ["05", "11"], "eth1",
         "edge3 -> edge1 loopback via s5"),
        ("2001:db8:lb:12::1/128", ["01", "12"], "eth2",
         "edge3 -> edge2 loopback via s1"),
    ],
}


def seg6_script(name):
    L = []
    a = L.append
    a("#!/bin/bash")
    a(f"# seg6-routes.sh - {name}: explicit SRv6 segment-list routes (deterministic path tests)")
    a("# Lab srv6-mesh. Every segment is an End(uN) SID 2001:db8:100:<NN>::1")
    a("# (2001:db8:100:2::1 == 2001:db8:100:02::1 - IPv6 leading zeros are optional).")
    a("# 'segs' are listed in TRAVERSAL order: segs[0] = first hop, last seg = final")
    a("# destination SID; the kernel encodes them into the SRH in reverse (SRH[0] = last).")
    a("# Apply inside the container:")
    a(f"#   docker cp configs/{name}/seg6-routes.sh clab-srv6-mesh-{name}:/tmp/seg6-routes.sh")
    a(f"#   docker exec -it clab-srv6-mesh-{name} bash /tmp/seg6-routes.sh")
    a("set -euo pipefail")
    a("")
    for dst, segs, dev, comment in SEG6[name]:
        segstr = ",".join(sid(s) for s in segs)
        a(f"# {comment}")
        a(f"#   dst {dst}   segs {segstr}   dev {dev}")
        a(f"ip -6 route replace {dst} \\")
        a(f"  encap seg6 mode encap segs {segstr} \\")
        a(f"  dev {dev}")
        a("")
    a("# ---- verify -------------------------------------------------------------")
    a("ip -6 route show encap seg6")
    for dst, segs, dev, comment in SEG6[name]:
        probe = dst if dst.endswith("/128") else dst.split("/")[0] + "1"
        a(f"ip -6 route get {probe}   # {comment}")
    a("")
    a("# ---- traffic tests ------------------------------------------------------")
    a("# ping -6 -c3 2001:db8:lan:<remote>::1        # ICMPv6 through the segment list")
    a("# traceroute -6 2001:db8:lan:<remote>::1      # hops show the SIDs (2001:db8:100:NN::1)")
    a("")
    a("# NOTE: without these static seg6 routes, reachability to remote LANs comes from")
    a("# BGP (edges advertise 2001:db8:lan:E::/64; with 'neighbor ... encapsulation srv6'")
    a("# FRR installs the route SRv6-encapsulated with the egress node's End SID). The")
    a("# static seg6 routes above are more specific / override and pin the exact path.")
    a("# Delete one with:  ip -6 route del <dst> encap seg6 mode encap segs <segs> dev <eth>")
    return "\n".join(L) + "\n"


# ------------------------------------------------------------------- main
def main():
    os.makedirs(CFG, exist_ok=True)
    for name, nd in nodes.items():
        d = os.path.join(CFG, name)
        os.makedirs(d, exist_ok=True)
        with open(os.path.join(d, "frr.conf"), "w") as f:
            f.write(frr_conf(name))
        if nd["kind"] == "sonic":
            with open(os.path.join(d, "config_db.json"), "w") as f:
                f.write(config_db(name))
        else:
            p = os.path.join(d, "seg6-routes.sh")
            with open(p, "w") as f:
                f.write(seg6_script(name))
            os.chmod(p, 0o755)
    print("generated files:")
    for root, _, files in sorted(os.walk(CFG)):
        for fn in sorted(files):
            print("  " + os.path.join(root, fn).replace(BASE + "/", ""))


if __name__ == "__main__":
    main()
