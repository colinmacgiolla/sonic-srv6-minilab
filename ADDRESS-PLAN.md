# srv6-mesh — Complete Address Plan

- **Lab name:** `srv6-mesh` (containerlab)
- **Address space:** `2001:db8::/32` (IETF documentation prefix) for all IPv6; IPv4 only for router-ids and management.
- **Companion document:** `ARCHITECTURE.md`
- This plan is authoritative: node names, links and addresses below match the shared design exactly.

## 0. Conventions

- **Management network:** clab default IPv4 `172.20.20.0/24` (gateway `172.20.20.1`; containerlab assigns each node's mgmt IPv4 automatically at deploy time — not fixed here).
- **sonic-vs interface mapping:** inside sonic-vs, clab `ethN` maps to SONiC `Ethernet((N-1)*4)`:

| clab endpoint | eth1 | eth2 | eth3 | eth4 | eth5 | eth6 |
|---|---|---|---|---|---|---|
| SONiC interface | Ethernet0 | Ethernet4 | Ethernet8 | Ethernet12 | Ethernet16 | Ethernet20 |

- On FRR edge nodes (`edge1..edge3`, kind linux) interfaces are used as-is: `eth1`, `eth2`.
- Link prefix convention: mesh links `2001:db8:10:XY::/64` (X<Y, sX side `::1`, sY side `::2`); edge links `2001:db8:20:SE::/64` (S = SONiC number, E = edge number; SONiC side `::1`, edge side `::2`).

## 1. Nodes

| Node | kind | image | Role |
|---|---|---|---|
| s1 | sonic-vs | docker-sonic-vs:latest | SONiC core (SRv6 transit) |
| s2 | sonic-vs | docker-sonic-vs:latest | SONiC core (SRv6 transit) |
| s3 | sonic-vs | docker-sonic-vs:latest | SONiC core (SRv6 transit) |
| s4 | sonic-vs | docker-sonic-vs:latest | SONiC core (SRv6 transit) |
| s5 | sonic-vs | docker-sonic-vs:latest | SONiC core (SRv6 transit) |
| edge1 | linux | frrouting/frr:latest | FRR edge (IS-IS SRv6 + BGP AS 65000, LAN 1) |
| edge2 | linux | frrouting/frr:latest | FRR edge (IS-IS SRv6 + BGP AS 65000, LAN 2) |
| edge3 | linux | frrouting/frr:latest | FRR edge (IS-IS SRv6 + BGP AS 65000, LAN 3) |

## 2. Management network

| Item | Value |
|---|---|
| Mgmt network | `172.20.20.0/24` (clab default, IPv4) |
| Gateway | `172.20.20.1` |
| Node mgmt IPs | auto-assigned by containerlab from `172.20.20.0/24` at deploy time |
| Access | `docker exec -it clab-srv6-mesh-<node> bash` (or ssh to the assigned mgmt IP) |

## 3. Loopback0 (per node)

| Node | Loopback0 IPv6 | Loopback0 IPv4 (router-id) |
|---|---|---|
| s1 | 2001:db8:lb::1/128 | 10.255.0.1/32 |
| s2 | 2001:db8:lb::2/128 | 10.255.0.2/32 |
| s3 | 2001:db8:lb::3/128 | 10.255.0.3/32 |
| s4 | 2001:db8:lb::4/128 | 10.255.0.4/32 |
| s5 | 2001:db8:lb::5/128 | 10.255.0.5/32 |
| edge1 | 2001:db8:lb:11::1/128 | 10.255.0.11/32 |
| edge2 | 2001:db8:lb:12::1/128 | 10.255.0.12/32 |
| edge3 | 2001:db8:lb:13::1/128 | 10.255.0.13/32 |

Loopback0 IPv6 is advertised in IS-IS and is the **BGP peering address** (iBGP full mesh over loopbacks).

## 4. SRv6 locators and SIDs (per node)

Locator = `2001:db8:100:NN::/64`; **End (uN) SID** = `2001:db8:100:NN::1/128` (BGP SRv6 transport SID); **End.DT6 SID** = `2001:db8:100:NN::2/128` (VPNv6).

| Node | NN | SRv6 locator | End (uN) SID | End.DT6 SID |
|---|---|---|---|---|
| s1 | 01 | 2001:db8:100:01::/64 | 2001:db8:100:01::1/128 | 2001:db8:100:01::2/128 |
| s2 | 02 | 2001:db8:100:02::/64 | 2001:db8:100:02::1/128 | 2001:db8:100:02::2/128 |
| s3 | 03 | 2001:db8:100:03::/64 | 2001:db8:100:03::1/128 | 2001:db8:100:03::2/128 |
| s4 | 04 | 2001:db8:100:04::/64 | 2001:db8:100:04::1/128 | 2001:db8:100:04::2/128 |
| s5 | 05 | 2001:db8:100:05::/64 | 2001:db8:100:05::1/128 | 2001:db8:100:05::2/128 |
| edge1 | 11 | 2001:db8:100:11::/64 | 2001:db8:100:11::1/128 | 2001:db8:100:11::2/128 |
| edge2 | 12 | 2001:db8:100:12::/64 | 2001:db8:100:12::1/128 | 2001:db8:100:12::2/128 |
| edge3 | 13 | 2001:db8:100:13::/64 | 2001:db8:100:13::1/128 | 2001:db8:100:13::2/128 |

Locator + End(uN) SID are advertised in IS-IS SRv6 (underlay). On s1..s5 they are provisioned in SONiC CONFIG_DB (`SRV6_LOCATOR_TABLE`, `SRV6_MY_SID_TABLE`) and programmed to the SAI datapath via APP_DB/ASIC_DB → syncd → SAI (see ARCHITECTURE.md §7).

## 5. Per-node interface map

### 5.1 SONiC core nodes (clab eth ↔ SONiC Ethernet ↔ neighbor)

| Node | clab eth | SONiC interface | Neighbor | Link prefix (see §6/§7) |
|---|---|---|---|---|
| s1 | eth1 | Ethernet0 | s2 | 2001:db8:10:12::/64 |
| s1 | eth2 | Ethernet4 | s3 | 2001:db8:10:13::/64 |
| s1 | eth3 | Ethernet8 | s4 | 2001:db8:10:14::/64 |
| s1 | eth4 | Ethernet12 | s5 | 2001:db8:10:15::/64 |
| s1 | eth5 | Ethernet16 | edge1 | 2001:db8:20:11::/64 |
| s1 | eth6 | Ethernet20 | edge3 | 2001:db8:20:13::/64 |
| s2 | eth1 | Ethernet0 | s1 | 2001:db8:10:12::/64 |
| s2 | eth2 | Ethernet4 | s3 | 2001:db8:10:23::/64 |
| s2 | eth3 | Ethernet8 | s4 | 2001:db8:10:24::/64 |
| s2 | eth4 | Ethernet12 | s5 | 2001:db8:10:25::/64 |
| s2 | eth5 | Ethernet16 | edge1 | 2001:db8:20:21::/64 |
| s3 | eth1 | Ethernet0 | s1 | 2001:db8:10:13::/64 |
| s3 | eth2 | Ethernet4 | s4 | 2001:db8:10:34::/64 |
| s3 | eth3 | Ethernet8 | s5 | 2001:db8:10:35::/64 |
| s3 | eth4 | Ethernet12 | s2 | 2001:db8:10:23::/64 |
| s3 | eth5 | Ethernet16 | edge2 | 2001:db8:20:32::/64 |
| s4 | eth1 | Ethernet0 | s1 | 2001:db8:10:14::/64 |
| s4 | eth2 | Ethernet4 | s5 | 2001:db8:10:45::/64 |
| s4 | eth3 | Ethernet8 | s2 | 2001:db8:10:24::/64 |
| s4 | eth4 | Ethernet12 | s3 | 2001:db8:10:34::/64 |
| s4 | eth5 | Ethernet16 | edge2 | 2001:db8:20:42::/64 |
| s5 | eth1 | Ethernet0 | s1 | 2001:db8:10:15::/64 |
| s5 | eth2 | Ethernet4 | s2 | 2001:db8:10:25::/64 |
| s5 | eth3 | Ethernet8 | s3 | 2001:db8:10:35::/64 |
| s5 | eth4 | Ethernet12 | s4 | 2001:db8:10:45::/64 |
| s5 | eth5 | Ethernet16 | edge3 | 2001:db8:20:53::/64 |

### 5.2 FRR edge nodes

| Node | Interface | Neighbor | Link prefix |
|---|---|---|---|
| edge1 | eth1 | s1 | 2001:db8:20:11::/64 |
| edge1 | eth2 | s2 | 2001:db8:20:21::/64 |
| edge2 | eth1 | s3 | 2001:db8:20:32::/64 |
| edge2 | eth2 | s4 | 2001:db8:20:42::/64 |
| edge3 | eth1 | s5 | 2001:db8:20:53::/64 |
| edge3 | eth2 | s1 | 2001:db8:20:13::/64 |

> **Endpoint numbering note:** the authoritative link list states the first-listed endpoint's `ethN` explicitly (s1 uses eth1–eth4 for its mesh links; s2 uses eth2–eth4; s3 uses eth2–eth3; s4 uses eth2; and the peer side of each s1-row link uses eth1). Where a peer-side `eth1` would collide on one node (s3, s4, s5 each have several mesh links), the peer-side interface is placed on the lowest free `ethN` in link order, preserving every explicitly stated endpoint. All 16 links (10 mesh + 6 edge), all pairs, and all addresses are exactly as specified.

## 6. Core full-mesh p2p links (10 links)

Prefix `2001:db8:10:XY::/64` for pair sX–sY (X<Y): **sX side = ::1, sY side = ::2**.

| # | Link (pair) | Prefix | sX side — node / clab eth / SONiC if / IP | sY side — node / clab eth / SONiC if / IP |
|---|---|---|---|---|
| 1 | s1–s2 (12) | 2001:db8:10:12::/64 | s1 / eth1 / Ethernet0 / 2001:db8:10:12::1 | s2 / eth1 / Ethernet0 / 2001:db8:10:12::2 |
| 2 | s1–s3 (13) | 2001:db8:10:13::/64 | s1 / eth2 / Ethernet4 / 2001:db8:10:13::1 | s3 / eth1 / Ethernet0 / 2001:db8:10:13::2 |
| 3 | s1–s4 (14) | 2001:db8:10:14::/64 | s1 / eth3 / Ethernet8 / 2001:db8:10:14::1 | s4 / eth1 / Ethernet0 / 2001:db8:10:14::2 |
| 4 | s1–s5 (15) | 2001:db8:10:15::/64 | s1 / eth4 / Ethernet12 / 2001:db8:10:15::1 | s5 / eth1 / Ethernet0 / 2001:db8:10:15::2 |
| 5 | s2–s3 (23) | 2001:db8:10:23::/64 | s2 / eth2 / Ethernet4 / 2001:db8:10:23::1 | s3 / eth4 / Ethernet12 / 2001:db8:10:23::2 |
| 6 | s2–s4 (24) | 2001:db8:10:24::/64 | s2 / eth3 / Ethernet8 / 2001:db8:10:24::1 | s4 / eth3 / Ethernet8 / 2001:db8:10:24::2 |
| 7 | s2–s5 (25) | 2001:db8:10:25::/64 | s2 / eth4 / Ethernet12 / 2001:db8:10:25::1 | s5 / eth2 / Ethernet4 / 2001:db8:10:25::2 |
| 8 | s3–s4 (34) | 2001:db8:10:34::/64 | s3 / eth2 / Ethernet4 / 2001:db8:10:34::1 | s4 / eth4 / Ethernet12 / 2001:db8:10:34::2 |
| 9 | s3–s5 (35) | 2001:db8:10:35::/64 | s3 / eth3 / Ethernet8 / 2001:db8:10:35::1 | s5 / eth3 / Ethernet8 / 2001:db8:10:35::2 |
| 10 | s4–s5 (45) | 2001:db8:10:45::/64 | s4 / eth2 / Ethernet4 / 2001:db8:10:45::1 | s5 / eth4 / Ethernet12 / 2001:db8:10:45::2 |

## 7. Edge p2p links (6 links, dual-homed edges)

Prefix `2001:db8:20:SE::/64` (S = SONiC number, E = edge number): **SONiC side = ::1, edge side = ::2**.

| # | Link | Prefix | SONiC side — node / clab eth / SONiC if / IP | Edge side — node / eth / IP |
|---|---|---|---|---|
| 1 | s1–edge1 | 2001:db8:20:11::/64 | s1 / eth5 / Ethernet16 / 2001:db8:20:11::1 | edge1 / eth1 / 2001:db8:20:11::2 |
| 2 | s2–edge1 | 2001:db8:20:21::/64 | s2 / eth5 / Ethernet16 / 2001:db8:20:21::1 | edge1 / eth2 / 2001:db8:20:21::2 |
| 3 | s3–edge2 | 2001:db8:20:32::/64 | s3 / eth5 / Ethernet16 / 2001:db8:20:32::1 | edge2 / eth1 / 2001:db8:20:32::2 |
| 4 | s4–edge2 | 2001:db8:20:42::/64 | s4 / eth5 / Ethernet16 / 2001:db8:20:42::1 | edge2 / eth2 / 2001:db8:20:42::2 |
| 5 | s5–edge3 | 2001:db8:20:53::/64 | s5 / eth5 / Ethernet16 / 2001:db8:20:53::1 | edge3 / eth1 / 2001:db8:20:53::2 |
| 6 | s1–edge3 | 2001:db8:20:13::/64 | s1 / eth6 / Ethernet20 / 2001:db8:20:13::1 | edge3 / eth2 / 2001:db8:20:13::2 |

## 8. Edge LANs (traffic source/destination prefixes, originated into BGP by the edge)

| Edge | LAN prefix | Edge address | Advertised into |
|---|---|---|---|
| edge1 | 2001:db8:lan:1::/64 | 2001:db8:lan:1::1 | iBGP AS 65000 (AFI/SAFI 2/1) |
| edge2 | 2001:db8:lan:2::/64 | 2001:db8:lan:2::1 | iBGP AS 65000 (AFI/SAFI 2/1) |
| edge3 | 2001:db8:lan:3::/64 | 2001:db8:lan:3::1 | iBGP AS 65000 (AFI/SAFI 2/1) |

The LAN prefix is configured on a loopback/dummy interface on the edge node (address `::1`) and originated into BGP.

## 9. BGP overlay

| Item | Value |
|---|---|
| AS | **65000** (all 8 nodes, iBGP) |
| Peering | full iBGP mesh among s1..s5, edge1..edge3 — 28 sessions, peered over **Loopback0 IPv6** (§3), `next-hop-self` |
| Address family | IPv6 unicast, **AFI/SAFI 2/1** (VPNv6 1/128 optional, using End.DT6 `::2` SIDs) |
| Router-id | Loopback0 IPv4 (§3) |
| SRv6 transport | IPv6 unicast routes carry the advertiser's **End (uN) SID** `2001:db8:100:NN::1` as next-hop/transport SID (RFC 9552 BGP-LU w/ SRv6); IGP (IS-IS SRv6) provides the paths to the SID locator |
| Originated prefixes | edge LANs (§8); loopbacks advertised in IS-IS and optionally in BGP |
| Underlay | IS-IS level-2, IPv6-only, SRv6 enabled, on all 16 p2p links (§6, §7) |

### BGP peer matrix (peer = Loopback0 IPv6 of the peer)

| Node \ Peer | s1 `lb::1` | s2 `lb::2` | s3 `lb::3` | s4 `lb::4` | s5 `lb::5` | edge1 `lb:11::1` | edge2 `lb:12::1` | edge3 `lb:13::1` |
|---|---|---|---|---|---|---|---|---|
| s1 | — | ✔ | ✔ | ✔ | ✔ | ✔ | ✔ | ✔ |
| s2 | ✔ | — | ✔ | ✔ | ✔ | ✔ | ✔ | ✔ |
| s3 | ✔ | ✔ | — | ✔ | ✔ | ✔ | ✔ | ✔ |
| s4 | ✔ | ✔ | ✔ | — | ✔ | ✔ | ✔ | ✔ |
| s5 | ✔ | ✔ | ✔ | ✔ | — | ✔ | ✔ | ✔ |
| edge1 | ✔ | ✔ | ✔ | ✔ | ✔ | — | ✔ | ✔ |
| edge2 | ✔ | ✔ | ✔ | ✔ | ✔ | ✔ | — | ✔ |
| edge3 | ✔ | ✔ | ✔ | ✔ | ✔ | ✔ | ✔ | — |

## 10. Deterministic path tests (static seg6 routes on edges)

Example on **edge1** — steer traffic to edge2's LAN via **s1** explicitly (segment list in SRH order: last-listed segment is visited first):

```
ip -6 route add 2001:db8:lan:2::/64 encap seg6 mode encap segs 2001:db8:100:12::1,2001:db8:100:01::1 dev eth1
# segments: [edge2 End SID 2001:db8:100:12::1 (final), s1 End SID 2001:db8:100:01::1 (first hop)]
# path: edge1 -> s1 -> ... -> edge2
```

General form: `ip -6 route add <dst> encap seg6 mode encap segs <sid1,sid2,...> dev <eth>` with SIDs taken from §4 (`2001:db8:100:NN::1`).
