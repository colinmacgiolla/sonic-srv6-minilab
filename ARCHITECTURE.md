# srv6-mesh — SRv6 Full-Mesh Lab on containerlab + SONiC: Architecture

- **Lab name:** `srv6-mesh`
- **Deliverables directory:** `the lab directory`
- **Companion document:** `ADDRESS-PLAN.md` — the complete, authoritative address/SID/interface plan. Every address, prefix, SID and interface name used in this lab comes from that document and must not diverge from it.

---

## 1. Purpose

`srv6-mesh` is a containerlab lab for **testing SRv6 (Segment Routing over IPv6, RFC 8402/8754/8986)** end-to-end:

- an **IS-IS level-2, IPv6-only underlay with SRv6 enabled**, advertising per-node locators and End(uN) SIDs;
- an **iBGP AS 65000 IPv6 overlay** (full mesh among all 8 nodes) that uses **SRv6 SIDs as transport** (next-hop = End SID of the advertising node; End.DT6 `::2` SID available for VPNv6);
- **SONiC (sonic-vs) core switches** whose SRv6 SIDs are programmed through the standard SONiC pipeline (CONFIG_DB → APP_DB → ASIC_DB → syncd → SAI → ASIC/SAI-VS);
- **FRR linux edge nodes** that originate LAN prefixes into BGP and steer traffic deterministically with **iproute2 static seg6 routes** (`encap seg6 mode encap segs ...`);
- a **5-node full mesh (K5)** core so that ECMP behavior (4 equal-cost paths between any two core nodes) and failure domains can be observed directly.

## 2. Lab at a glance

| Item | Value |
|---|---|
| Lab name | `srv6-mesh` |
| Platform | containerlab (clab) |
| Core nodes | `s1`..`s5` — kind `sonic-vs`, image `docker-sonic-vs:latest` |
| Edge nodes | `edge1`..`edge3` — kind `linux`, image `frrouting/frr:latest` (FRR for IS-IS SRv6 / BGP; iproute2 for seg6 encap in traffic tests) |
| Links | 10 core full-mesh p2p links + 6 edge p2p links (edges dual-homed) = 16 links total |
| Management | clab default IPv4 network `172.20.20.0/24` |
| Address space | `2001:db8::/32` (documentation prefix) |
| Underlay | IS-IS level-2, IPv6-only, SRv6 enabled |
| Overlay | iBGP AS 65000, IPv6 unicast (AFI/SAFI 2/1), full iBGP mesh over loopbacks, SRv6 transport |

**sonic-vs interface mapping (important):** inside a sonic-vs container, clab `ethN` maps to SONiC `Ethernet((N-1)*4)`:

| clab endpoint | eth1 | eth2 | eth3 | eth4 | eth5 | eth6 |
|---|---|---|---|---|---|---|
| SONiC interface | Ethernet0 | Ethernet4 | Ethernet8 | Ethernet12 | Ethernet16 | Ethernet20 |

On the FRR edge nodes, `eth1`/`eth2` are used as-is.

## 3. Topology

### 3.1 Core full mesh (K5) + dual-homed edges

```
   CORE FULL MESH — every pair among s1..s5 is connected by exactly one p2p link
   (10 links: 12,13,14,15,23,24,25,34,35,45)

                      s1
                     /|\
                    / | \
                   /  |  \
                  /   |   \
                s5----+----s2        outer ring  : s1-s2, s2-s3, s3-s4, s4-s5, s5-s1
                 |\   |   /|         inner star  : s1-s3, s1-s4, s2-s4, s2-s5, s3-s5
                 | \  |  / |
                 |  \ | /  |
                 |   \|/   |
                s4----+----s3

   EDGE ATTACHMENTS (6 links, each edge dual-homed to two SONiC nodes)

     edge1 (FRR)                edge2 (FRR)                edge3 (FRR)
     +-------+                  +-------+                  +-------+
     |eth1   |eth2              |eth1   |eth2              |eth1   |eth2
     v       v                  v       v                  v       v
    s1:eth5 s2:eth5           s3:eth5 s4:eth5            s5:eth5 s1:eth6
```

### 3.2 Link inventory (logical pairs — per-endpoint interface names and IPs are in ADDRESS-PLAN.md)

- **Mesh (10):** s1–s2, s1–s3, s1–s4, s1–s5, s2–s3, s2–s4, s2–s5, s3–s4, s3–s5, s4–s5
- **Edge (6):** edge1–s1, edge1–s2, edge2–s3, edge2–s4, edge3–s5, edge3–s1

## 4. Node roles

| Role | Nodes | Image | Function |
|---|---|---|---|
| SONiC core / SRv6 transit | `s1`..`s5` | `docker-sonic-vs:latest` (kind `sonic-vs`) | Run the SONiC control plane (CONFIG_DB/swss/syncd/SAI-VS). The bundled FRR inside sonic-vs runs the **IS-IS SRv6 underlay** and the **iBGP overlay**; SONiC's CONFIG_DB `SRV6_*` tables program the node's locators/End SIDs into the SAI datapath. Forward SRv6-encapsulated traffic between edges and between core nodes. |
| FRR edge / SRv6 source-sink | `edge1`..`edge3` | `frrouting/frr:latest` (kind `linux`) | Run FRR with **IS-IS SRv6** (underlay) and **BGP** (overlay, AS 65000). Each edge originates its **LAN prefix** (`2001:db8:lan:E::/64`) into BGP. Use **iproute2 static seg6 routes** (`ip -6 route add <dst> encap seg6 mode encap segs <sid1,sid2,...> dev <eth>`) for deterministic path tests. Act as traffic source/destination. |

## 5. Addressing summary

Full tables are in `ADDRESS-PLAN.md`. Summary:

- **Mgmt:** clab default `172.20.20.0/24` (IPv4), assigned automatically by containerlab at deploy time.
- **Loopback0 IPv6:** `sN` = `2001:db8:lb::N/128` (N=1..5); `edgeE` = `2001:db8:lb:1E::1/128` (E=1..3 → `lb:11::1`, `lb:12::1`, `lb:13::1`).
- **Loopback0 IPv4 (router-id):** `sN` = `10.255.0.N/32`; `edgeE` = `10.255.0.1E/32`.
- **SRv6 locator per node:** `2001:db8:100:NN::/64` (NN = `01`..`05` for s1..s5; `11`,`12`,`13` for edge1..edge3). **End (uN) SID** = `2001:db8:100:NN::1/128`; **End.DT6 SID** = `2001:db8:100:NN::2/128` (VPNv6).
- **Mesh p2p links:** `2001:db8:10:XY::/64` for sX–sY (X<Y), sX side `::1`, sY side `::2`.
- **Edge p2p links:** `2001:db8:20:SE::/64` (S = SONiC number, E = edge number), SONiC side `::1`, edge side `::2`.
- **Edge LANs:** edge1 `2001:db8:lan:1::/64`, edge2 `2001:db8:lan:2::/64`, edge3 `2001:db8:lan:3::/64`, edge address `::1`, advertised into BGP.
- **BGP:** AS 65000 on all 8 nodes; iBGP full mesh (28 sessions) over IPv6 loopbacks; AFI/SAFI IPv6 unicast (2/1).

## 6. SRv6 design

### 6.1 Locators and SIDs

Each of the 8 nodes owns one **SRv6 locator** `2001:db8:100:NN::/64` (uSID-style: the locator prefix identifies the node; the low 64 bits carry the function). Within the locator:

- **End (uN) SID** `2001:db8:100:NN::1/128` — endpoint function with uN (decapsulate-and-forward / "END with uN flavor" semantics for micro-SID style processing); used as the **BGP next-hop / transport SID** for IPv6 unicast routes.
- **End.DT6 SID** `2001:db8:100:NN::2/128` — decapsulate + IPv6 table lookup; used for **VPNv6** (and optionally as an alternative transport SID).

The locator + End(uN) SID are advertised in **IS-IS** (SRv6 locator sub-TLV / SID advertisement) so every node learns every other node's SID and the IGP path (with metric) to its locator.

### 6.2 Underlay — IS-IS level-2, IPv6-only, SRv6

- IS-IS **level-2 only**, **IPv6-only** (no IPv4/MT IPv4 adjacencies needed; IPv4 router-id only for BGP).
- Each node advertises its **Loopback0** (`2001:db8:lb::N/128` / `lb:1E::1`) and its **SRv6 locator with the End(uN) SID** (`2001:db8:100:NN::1`).
- All 16 p2p links are IS-IS-enabled IPv6 point-to-point adjacencies with equal default metrics → ECMP (see §8).
- Runs in **FRR on every node** — on edge1..3 in the FRR container, on s1..s5 in the FRR instance bundled in the sonic-vs image (configured via `/etc/frr/frr.conf` / `vtysh`; SONiC's CONFIG_DB does not model IS-IS, so the underlay is FRR-managed while the SIDs are additionally provisioned into the SAI datapath via SONiC SRV6 tables, see §7).

### 6.3 Overlay — iBGP AS 65000, IPv6 unicast, SRv6 transport

- **AS 65000** on all 8 nodes; **full iBGP mesh** (every node peers with every other node over its Loopback0 IPv6) — 28 sessions; `next-hop-self` for IPv6 unicast.
- Address family: **IPv6 unicast (AFI/SAFI 2/1)**; VPNv6 (AFI/SAFI 1/128) is optional and uses the End.DT6 SID `::2`.
- **SRv6 transport:** IPv6 unicast routes are advertised with the advertiser's **End SID** (`2001:db8:100:NN::1`) as the next-hop/SRv6 SID (BGP-LU with SRv6 per RFC 9552, or an equivalent SID-attribute mapping). The data plane therefore encapsulates with the destination node's End SID and the IGP resolves ECMP paths to that SID's locator.
- **Edges originate their LANs**: edge1 → `2001:db8:lan:1::/64`, edge2 → `2001:db8:lan:2::/64`, edge3 → `2001:db8:lan:3::/64`, reachable fabric-wide via SRv6.

### 6.4 Deterministic path tests — static seg6 routes on the edges

For tests that must not depend on ECMP hashing, the FRR edges install **iproute2 static seg6 routes** with an explicit segment list:

```
# example on edge1: send traffic to edge2's LAN via s1 (explicit segment list)
# note: iproute2 'segs' follows SRH order — the LAST address listed is the FIRST segment visited
ip -6 route add 2001:db8:lan:2::/64 encap seg6 mode encap segs 2001:db8:100:12::1,2001:db8:100:01::1 dev eth1
#   segment list (SRH order): [edge2 End SID ::1 (final), s1 End SID ::1 (first hop)]
#   => path: edge1 -> s1 -> ... -> edge2, pinned regardless of ECMP hash
```

## 7. How SRv6 SIDs flow through SONiC (s1..s5)

SONiC is Redis-centric; daemons communicate through Redis pub/sub. The SRv6 SID lifecycle on a sonic-vs node:

```
 CONFIG_DB (Redis DB 4)                 swss (orchagent / srv6mgrd)          ASIC_DB (Redis DB 1)            syncd                      SAI -> ASIC
 ---------------------                 ---------------------------          ---------------------           -----                      -----------
 SRV6_LOCATOR_TABLE|loc01  ─┐
 SRV6_MY_SID_TABLE|<sid>  ─┼─ subscribe ─> validate + translate ─> SRV6 tables in SAI ─┐
 LOOPBACK_INTERFACE,       │                                    object form           │ subscribe
 INTERFACE, BGP_NEIGHBOR    │                                                           v        create_my_srv6_sid /
                            │                                              (SRV6_MY_SID_TABLE,      create_srv6_sid_list
 FRR (isisd/bgpd) --FPM--> fpmsyncd --> APP_DB (DB 0) ROUTE_TABLE ─> RouteOrch ─> ROUTE_TABLE ─┘        (sairedis) --> libsai --> ASIC MySID/SID-list
                                                           (routes w/ SRv6 encap)                create_route_entry w/ SRv6 SID
```

Step by step:

1. **CONFIG_DB (DB 4)** — desired state, written via CLI/`config_db.json`/YANG/gNMI:
   - `SRV6_LOCATOR_TABLE|2001:db8:100:01::/64` — the node locator (prefix, type, uN bits);
   - `SRV6_MY_SID_TABLE|2001:db8:100:01::1` — local SID entries: End(uN) `::1` and End.DT6 `::2`, bound to the locator, with action (END / END_DT6) and decap/encap behavior;
   - `LOOPBACK_INTERFACE`, `INTERFACE` (p2p IPs), `BGP_NEIGHBOR` for addressing and overlay peering.
2. **swss** — `srv6mgrd`/orchagent subscribes to the CONFIG_DB SRV6 tables, validates them against the YANG model, and writes **SAI-object form** entries into **ASIC_DB (DB 1)** (`SRV6_MY_SID_TABLE`, `SRV6_SID_LIST_TABLE`). In parallel, FRR's `fpmsyncd` streams routes (BGP routes carrying SRv6 SIDs) into **APP_DB (DB 0)** `ROUTE_TABLE`, and orchagent's `RouteOrch` translates them into ASIC_DB `ROUTE_TABLE` entries with SRv6 encap attributes.
3. **syncd** — subscribes to ASIC_DB, translates the SAI objects into SAI API calls (`create_my_srv6_sid_entry`, `create_srv6_sidlist_entry`, `create_route_entry` with SRv6 SID/encap attributes) via sairedis, and calls the vendor `libsai.so`.
4. **SAI → ASIC** — the ASIC programs its **MySID table** (local SID lookup: decap/forward per SID action) and the FIB (routes with SRv6 encap). Forwarding then works as: packet arrives with outer DA = active SID → ASIC MySID/locator lookup → SRv6 SID processing (END: decap or forward to next SID; uN: pop/forward) → out the IGP-resolved ECMP next-hop group.
5. **sonic-vs specifics** — in `docker-sonic-vs`, syncd runs against **SAI-VS**, the software "virtual switch" implementation of SAI. The whole pipeline above is identical, but the final step lands in the SAI-VS process instead of silicon. SRv6 support therefore depends on SAI-VS implementing the SRv6 SAI objects (see caveats §9).

**Verification on s1..s5:**

```
redis-cli -n 4 HGETALL 'SRV6_MY_SID_TABLE|2001:db8:100:01::1'   # CONFIG_DB desired SID
redis-cli -n 1 KEYS 'SRV6*'                                     # ASIC_DB SRV6 tables
redis-cli -n 1 HGETALL 'SRV6_MY_SID_TABLE|2001:db8:100:01::1'   # SAI-object form
show srv6 locator                                               # SONiC CLI
show srv6 sid
vtysh -c 'show ipv6 route' ; vtysh -c 'show ipv6 bgp summary'   # FRR dataplane state
```

## 8. Failure domains and ECMP behavior in the full mesh

- **Topology:** K5 among s1..s5 — every core node has **4 direct mesh links**; between any two core nodes there is **1 direct path + 3 one-transit paths = 4 equal-cost paths** (all IS-IS metrics equal by default).
- **ECMP:** IS-IS installs the 4 equal-cost paths to each remote loopback/locator. In BGP, the overlay route carries the destination's End SID; the IGP resolves that SID's locator to a **next-hop group of 4**. In SONiC this is `RouteOrch` → ASIC_DB `ROUTE_TABLE` + SAI `sai_next_hop_group` (4 members) → syncd → ASIC ECMP hash. Hash is typically 5-tuple (src/dst IP, proto, L4 ports; IPv6 flow label usable as entropy). Result: flows between two endpoints spread over all 4 paths; a single flow always takes one deterministic path.
- **Failure domains:**
  1. **Single link failure** (any of the 10 mesh links): the affected pair still has 3 ECMP paths via the other core nodes; IS-IS reconverges (sub-second with fast hellos/BFD; TI-LFA optional) and the next-hop group shrinks from 4 to 3. No BGP session is affected (peering is over loopbacks, which stay reachable).
  2. **Single core node failure** (e.g. s3 down): its 4 mesh links and its loopback/SID go down; all other nodes reach each other via the remaining K4 (still 3 ECMP paths between any surviving pair); BGP sessions to s3 drop and its SIDs are withdrawn. Edges dual-homed to s3 (edge2) still reach the fabric through their other attachment (s4).
  3. **Single edge link failure** (any of the 6 edge links): the edge is dual-homed, so it keeps one IS-IS adjacency and one BGP path into the fabric; its LAN prefix stays reachable.
  4. **Edge node failure:** its LAN prefix is withdrawn from BGP; the fabric itself is unaffected.
- **SRv6 + ECMP interaction:** with a single End SID per route, path selection inside the fabric is per-flow ECMP to the SID locator (outer DA = End SID, intermediate nodes forward on the locator route). **Deterministic paths** (required for repeatable tests) are achieved with explicit segment lists via the static seg6 routes on the edges (§6.4), which pin the exact node sequence and bypass ECMP hashing.
- **Traffic matrix:** edge LANs (edge1/2/3) are the only sources/destinations; all edge-to-edge traffic transits the K5 core over SRv6.

## 9. Caveats (must be verified at deploy time)

1. **sonic-vs / SAI-VS SRv6 support must be verified at deploy time.** `docker-sonic-vs` uses the SAI virtual switch; SRv6 support depends on the SONiC release and on SAI-VS implementing the SRv6 SAI objects. At deploy time check on each sN:
   - `redis-cli -n 1 KEYS 'SRV6*'` — are the ASIC_DB SRV6 tables (`SRV6_MY_SID_TABLE`, `SRV6_SID_LIST_TABLE`) populated after configuring `SRV6_MY_SID_TABLE` in CONFIG_DB?
   - `show srv6 locator` / `show srv6 sid` — do the SONiC CLI SRv6 commands exist and show the configured SIDs?
   - If the tables are absent or the SAI calls fail in syncd logs (`journalctl -u syncd`), SAI-VS lacks SRv6 datapath support.
2. **FRR version:** the bundled FRR must support SRv6 — **FRR >= 8.x** (IS-IS SRv6 extensions, BGP-LU with SRv6 per RFC 9552, seg6 local SID manager). `frrouting/frr:latest` is expected to satisfy this, but verify with `vtysh -c 'show version'` on edge1..3 and in the sonic-vs FRR on s1..s5. iproute2 with seg6 encap support is required on the edges (`ip -6 route ... encap seg6 mode encap segs ...`).
3. **IS-IS on SONiC nodes is FRR-managed** (see §6.2): configure IS-IS SRv6 in the sonic-vs bundled FRR (`/etc/frr/frr.conf` / `vtysh`) and keep the SONiC `SRV6_*` CONFIG_DB tables consistent with FRR's locator/SID config so both the SAI datapath and the FRR control plane agree on the SIDs.
4. **sonic-vs interface mapping:** clab `ethN` ↔ SONiC `Ethernet((N-1)*4)` (§2). All SONiC-side config (INTERFACE table, IS-IS interfaces, ACLs) must use the `EthernetN` names.
5. **Management:** clab default `172.20.20.0/24`; node mgmt addresses are auto-assigned at deploy (not fixed by this design).
6. **Fallback if sonic-vs lacks SRv6 SAI support:** replace the `sonic-vs` kind nodes with kind `frrouting/frr` nodes (same names/links/addresses) to **validate the SRv6 data plane** (encap/decap, SID processing, ECMP, segment lists) end-to-end, while keeping the `sonic-vs` nodes in the lab for **SONiC configuration validation** (CONFIG_DB/YANG SRV6 tables, `show srv6`, pipeline inspection) — i.e. split validation into "control/config plane on SONiC" vs "data plane on FRR".

## 10. Verification checklist

On **s1..s5** (sonic-vs):

```
show srv6 locator ; show srv6 sid
redis-cli -n 4 KEYS 'SRV6*' ; redis-cli -n 1 KEYS 'SRV6*'
redis-cli -n 0 HGETALL 'ROUTE_TABLE:2001:db8:lb:11::1/128'
vtysh -c 'show isis database' ; vtysh -c 'show isis srv6'      # IS-IS SRv6 locators/SIDs
vtysh -c 'show ipv6 bgp summary'                               # iBGP AS 65000 over loopbacks
vtysh -c 'show ipv6 route 2001:db8:lan:2::/64'                 # LAN route w/ SRv6 SID
show ipv6 interface brief
```

On **edge1..3** (FRR):

```
vtysh -c 'show version'                                        # FRR >= 8.x
vtysh -c 'show isis database' ; vtysh -c 'show ipv6 bgp summary'
ip -6 route show                                               # incl. static seg6 encap routes
ip -6 route add 2001:db8:lan:2::/64 encap seg6 mode encap segs <edge2-sid>,<sX-sid> dev <eth>   # deterministic path test
ping6 / traceroute6 -6 <remote LAN>                            # observe SRH via tcpdump on transit links
```
