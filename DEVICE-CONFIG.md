# srv6-mesh — DEVICE-CONFIG.md

SRv6 full-mesh lab on **containerlab + SONiC**: five SONiC `sonic-vs` switches
(`s1..s5`) in a full physical mesh, with three FRR-based Linux edges
(`edge1..edge3`) dual-homed into the mesh. Underlay = IS-IS level-2, IPv6-only,
SRv6; overlay = iBGP AS 65000, IPv6 unicast (AFI/SAFI 2/1) over loopbacks with
SRv6 transport. All addressing is in the `2001:db8::/32` documentation space;
management is the containerlab default `172.20.20.0/24`.

```
srv6-lab/
├── srv6-mesh.clab.yml          # containerlab topology (deploy this first)
├── gen-configs.py              # regenerates all files under configs/ from the design
├── configs/
│   ├── s1..s5/frr.conf         # FRR config per SONiC node (vtysh)
│   ├── s1..s5/config_db.json   # minimal SONiC CONFIG_DB snippet per node
│   ├── edge1..3/frr.conf       # FRR config per Linux edge
│   └── edge1..3/seg6-routes.sh # iproute2 explicit SRv6 segment-list routes
└── DEVICE-CONFIG.md            # this file
```

---

## 1. Topology and interface mapping

Deploy with:

```bash
cd the lab directory
sudo clab deploy -t srv6-mesh.clab.yml      # containers: clab-srv6-mesh-s1 ... clab-srv6-mesh-edge3
sudo clab inspect -t srv6-mesh.clab.yml --all
```

Inside `sonic-vs`, clab `ethN` maps to **`Ethernet((N-1)*4)`**:
`eth1=Ethernet0, eth2=Ethernet4, eth3=Ethernet8, eth4=Ethernet12, eth5=Ethernet16, eth6=Ethernet20`.
On the Linux edges the interfaces keep their clab names (`eth1`, `eth2`, `eth3`).

The design lists each mesh pair as `sX:ethK-sY:eth1`; the `sY:eth1` is a placeholder
(a literal second use of `eth1` would collide in containerlab). Each node's ports are
therefore numbered by order of first appearance in the design's link list — node pairs,
link prefixes and addresses are exactly per design. Resolved mapping:

| Link | clab endpoints | prefix | sX side | sY side |
|---|---|---|---|---|
| s1–s2 | s1:eth1 — s2:eth1 | 2001:db8:10:12::/64 | s1 Ethernet0 ::1 | s2 Ethernet0 ::2 |
| s1–s3 | s1:eth2 — s3:eth1 | 2001:db8:10:13::/64 | s1 Ethernet4 ::1 | s3 Ethernet0 ::2 |
| s1–s4 | s1:eth3 — s4:eth1 | 2001:db8:10:14::/64 | s1 Ethernet8 ::1 | s4 Ethernet0 ::2 |
| s1–s5 | s1:eth4 — s5:eth1 | 2001:db8:10:15::/64 | s1 Ethernet12 ::1 | s5 Ethernet0 ::2 |
| s2–s3 | s2:eth2 — s3:eth4 | 2001:db8:10:23::/64 | s2 Ethernet4 ::1 | s3 Ethernet12 ::2 |
| s2–s4 | s2:eth3 — s4:eth3 | 2001:db8:10:24::/64 | s2 Ethernet8 ::1 | s4 Ethernet8 ::2 |
| s2–s5 | s2:eth4 — s5:eth2 | 2001:db8:10:25::/64 | s2 Ethernet12 ::1 | s5 Ethernet4 ::2 |
| s3–s4 | s3:eth2 — s4:eth4 | 2001:db8:10:34::/64 | s3 Ethernet4 ::1 | s4 Ethernet12 ::2 |
| s3–s5 | s3:eth3 — s5:eth3 | 2001:db8:10:35::/64 | s3 Ethernet8 ::1 | s5 Ethernet8 ::2 |
| s4–s5 | s4:eth2 — s5:eth4 | 2001:db8:10:45::/64 | s4 Ethernet4 ::1 | s5 Ethernet12 ::2 |
| s1–edge1 | s1:eth5 — edge1:eth1 | 2001:db8:20:11::/64 | s1 Ethernet16 ::1 | edge1 eth1 ::2 |
| s2–edge1 | s2:eth5 — edge1:eth2 | 2001:db8:20:21::/64 | s2 Ethernet16 ::1 | edge1 eth2 ::2 |
| s3–edge2 | s3:eth5 — edge2:eth1 | 2001:db8:20:32::/64 | s3 Ethernet16 ::1 | edge2 eth1 ::2 |
| s4–edge2 | s4:eth5 — edge2:eth2 | 2001:db8:20:42::/64 | s4 Ethernet16 ::1 | edge2 eth2 ::2 |
| s5–edge3 | s5:eth5 — edge3:eth1 | 2001:db8:20:53::/64 | s5 Ethernet16 ::1 | edge3 eth1 ::2 |
| s1–edge3 | s1:eth6 — edge3:eth2 | 2001:db8:20:13::/64 | s1 Ethernet20 ::1 | edge3 eth2 ::2 |

Edge LANs (traffic sources/destinations) are configured as a **secondary address on
each edge's Loopback0** — `edge1 = 2001:db8:lan:1::1/64`, `edge2 = 2001:db8:lan:2::1/64`,
`edge3 = 2001:db8:lan:3::1/64` (no physical interface is needed; an unlinked clab
endpoint such as `edge:eth3` does not exist inside the container, and the design's
LAN prefixes are what matter — they are originated into BGP).

> Companion documents from the shared design: `ADDRESS-PLAN.md` (authoritative
> address/SID/interface tables — the peer-side `eth` resolution there matches the
> mapping above exactly) and `ARCHITECTURE.md` (pipeline, ECMP, failure cases).
> Deploy with **`srv6-mesh.clab.yml`** (deployable, endpoints resolved per
> ADDRESS-PLAN.md §5.1); `topology.clab.yml` is the literal design listing.

## 2. Address plan (all must match the design)

| Node | Loopback0 IPv6 | Loopback0 IPv4 (router-id) | SRv6 locator (NN) | End(uN) SID |
|---|---|---|---|---|
| s1 | 2001:db8:lb::1/128 | 10.255.0.1/32 | 2001:db8:100:**01**::/64 | 2001:db8:100:01::1/128 |
| s2 | 2001:db8:lb::2/128 | 10.255.0.2/32 | 2001:db8:100:**02**::/64 | 2001:db8:100:02::1/128 |
| s3 | 2001:db8:lb::3/128 | 10.255.0.3/32 | 2001:db8:100:**03**::/64 | 2001:db8:100:03::1/128 |
| s4 | 2001:db8:lb::4/128 | 10.255.0.4/32 | 2001:db8:100:**04**::/64 | 2001:db8:100:04::1/128 |
| s5 | 2001:db8:lb::5/128 | 10.255.0.5/32 | 2001:db8:100:**05**::/64 | 2001:db8:100:05::1/128 |
| edge1 | 2001:db8:lb:11::1/128 | 10.255.0.11/32 | 2001:db8:100:**11**::/64 | 2001:db8:100:11::1/128 |
| edge2 | 2001:db8:lb:12::1/128 | 10.255.0.12/32 | 2001:db8:100:**12**::/64 | 2001:db8:100:12::1/128 |
| edge3 | 2001:db8:lb:13::1/128 | 10.255.0.13/32 | 2001:db8:100:**13**::/64 | 2001:db8:100:13::1/128 |

- IS-IS NET: `49.0000.0000.0000.000N.00` (N = 1..5, 11, 12, 13).
- Mesh p2p links: `2001:db8:10:XY::/64` for sX–sY (X<Y), sX = `::1`, sY = `::2`
  (pairs 12, 13, 14, 15, 23, 24, 25, 34, 35, 45) — see table above.
- Edge p2p links: `2001:db8:20:SE::/64`, SONiC side `::1`, edge side `::2` — see table above.
- Note: IPv6 leading zeros are optional, so `2001:db8:100:2::1` == `2001:db8:100:02::1`.

## 3. Control plane

- **Underlay** — IS-IS level-2 (`is-type level-2`), IPv6-only, SRv6 enabled.
  Each node advertises its loopback (passive) and its SRv6 locator with the static
  End(uN) SID (`2001:db8:100:NN::1`, behavior `end`). P2P links use
  `isis network point-to-point`. On FRR 10.7 the loopback is made passive
  per-interface: bind it first (`ip router isis 1` / `ipv6 router isis 1`),
  then `isis passive` — a bare `isis passive` fails YANG validation because the
  per-interface `isis` container's `area-tag` is mandatory and the container only
  exists once the interface is IS-IS-enabled (router-level `passive-interface`
  was removed in FRR 10.7).
- **Overlay** — iBGP AS 65000, `address-family ipv6 unicast`, full mesh among all 8
  nodes over Loopback0 IPv6 (`neighbor <lb6> remote-as 65000`,
  `update-source Loopback0`, `activate`, `next-hop-self`, `encapsulation srv6` —
  SRv6 transport: next-hop resolved to the egress node's End SID).
  Optionally an End.DT6 SID `2001:db8:100:NN::2` can be added per node for VPNv6.
- **Edges** advertise their LAN into BGP: `network 2001:db8:lan:E::/64`.
- **Deterministic path tests** — iproute2 static seg6 routes on the edges
  (`configs/edge*/seg6-routes.sh`), e.g. edge1→edge3 LAN via s2,s5:
  `ip -6 route replace 2001:db8:lan:3::/64 encap seg6 mode encap segs 2001:db8:100:02::1,2001:db8:100:05::1,2001:db8:100:13::1 dev eth2`.

## 4. What each file is

- `configs/sN/frr.conf` — complete FRR config for SONiC node `sN` (NN = 0N):
  SRv6 locator + static End(uN) SID, IS-IS level-2 IPv6, per-interface IPv6
  addresses per the address plan (Ethernet0/4/8/12/16/20), iBGP AS 65000 to the
  other 7 nodes' loopbacks with `activate` / `next-hop-self` / `encapsulation srv6`.
  Header comments carry the node's addresses and `show` notes.
- `configs/sN/config_db.json` — minimal SONiC CONFIG_DB snippet for `sN`:
  `LOOPBACK_INTERFACE` (`Loopback0|<v4>/32`, `Loopback0|<v6>/128`),
  `INTERFACE` entries `EthernetN|<v6 addr>/64` for every mesh/edge link, and
  optional `BGP_NEIGHBOR` entries (one per peer loopback, `asn 65000`).
  **FRR-direct vs config_db:** in this lab, routing is driven directly in FRR via
  `frr.conf` + `vtysh` (IS-IS SRv6 and BGP SRv6 encapsulation have no CONFIG_DB
  equivalent). `BGP_NEIGHBOR` is optional — it only lets `bgpcfgd` render plain
  iBGP from CONFIG_DB. Do not run `config reload` after vtysh changes without
  re-applying `frr.conf`, because a reload regenerates the FRR BGP config from
  CONFIG_DB and would drop the vtysh-only BGP/SRv6 lines.
- `configs/edgeE/frr.conf` — FRR config for Linux edge `edgeE` (locator NN = 1E):
  same IS-IS/SRv6 underlay on `eth1`/`eth2` (to the two attached SONiC nodes),
  LAN prefix `2001:db8:lan:E::/64` on Loopback0 (secondary, edge address `::1`),
  iBGP AS 65000 full mesh, `network 2001:db8:lan:E::/64`.
- `configs/edgeE/seg6-routes.sh` — iproute2 explicit SRv6 segment-list routes for
  deterministic path tests, e.g. on edge1:
  - edge1→edge3 LAN via s2,s5: `segs 2001:db8:100:02::1,2001:db8:100:05::1,2001:db8:100:13::1 dev eth2`
  - edge1→edge2 LAN via s3,s4: `segs 2001:db8:100:03::1,2001:db8:100:04::1,2001:db8:100:12::1 dev eth1`
  plus loopback probes, verify (`ip -6 route show encap seg6`, `ip -6 route get …`)
  and a note that without them, remote LANs are reachable via BGP-learned routes
  (SRv6-encapsulated with the egress End SID thanks to `encapsulation srv6`).

## 5. How to apply after `clab deploy`

### 5.1 SONiC nodes s1..s5 (sonic-vs)

Wait for the switch to boot fully (`show version` works, `systemctl status swss` OK).
Then, per node (example for s1):

```bash
# (a) L3 interface addresses + loopbacks from CONFIG_DB (optional but recommended)
docker cp configs/s1/config_db.json clab-srv6-mesh-s1:/etc/sonic/config_db.json
# or merge just the tables, e.g.:
docker exec -it clab-srv6-mesh-s1 sonic-cfggen --write-to-db configs/s1/config_db.json   # if file is mounted
docker exec -it clab-srv6-mesh-s1 config load -y /etc/sonic/config_db.json              # apply + persist

# (b) Routing (IS-IS SRv6 + iBGP SRv6) directly in FRR — the lab's main method
docker cp configs/s1/frr.conf clab-srv6-mesh-s1:/etc/frr/frr.conf
docker exec -it clab-srv6-mesh-s1 vtysh -f /etc/frr/frr.conf        # apply live
# alternative: paste the file inside vtysh:  docker exec -it clab-srv6-mesh-s1 vtysh
#              then 'configure terminal' and paste; finish with 'end'
# to make it survive an FRR restart instead of vtysh -f:
#   docker exec -it clab-srv6-mesh-s1 systemctl restart frr
#   (note: SONiC regenerates FRR config from CONFIG_DB on 'config reload' —
#    re-apply vtysh -f frr.conf afterwards, or keep BGP_NEIGHBOR in CONFIG_DB
#    and stop bgpcfgd: docker exec -it clab-srv6-mesh-s1 systemctl stop bgpcfgd)
```

Equivalent one-liner per node:

```bash
for n in s1 s2 s3 s4 s5; do
  docker cp configs/$n/frr.conf clab-srv6-mesh-$n:/etc/frr/frr.conf
  docker exec -it clab-srv6-mesh-$n vtysh -f /etc/frr/frr.conf
done
```

If you prefer `sonic-cfggen` over `config load` for the JSON snippet:
`docker exec -it clab-srv6-mesh-sN sonic-cfggen -j configs/sN/config_db.json --write-to-db`
(mount or `docker cp` the file into the container first).

### 5.2 FRR edges edge1..edge3 (kind linux, frrouting/frr)

```bash
for e in edge1 edge2 edge3; do
  docker cp configs/$e/frr.conf clab-srv6-mesh-$e:/etc/frr/frr.conf
  docker exec -it clab-srv6-mesh-$e supervisorctl restart all   # frrouting/frr image runs FRR under supervisord
  # or apply live without restart:
  # docker exec -it clab-srv6-mesh-$e vtysh -f /etc/frr/frr.conf
done
# deterministic SRv6 path-test routes:
for e in edge1 edge2 edge3; do
  docker cp configs/$e/seg6-routes.sh clab-srv6-mesh-$e:/tmp/seg6-routes.sh
  docker exec -it clab-srv6-mesh-$e bash /tmp/seg6-routes.sh
done
```

## 6. Expected verification

On any SONiC node (`docker exec -it clab-srv6-mesh-sN vtysh` or the SONiC CLI), and on
edges (`docker exec -it clab-srv6-mesh-edgeE vtysh`):

```bash
# IS-IS underlay
show isis adjacency                          # 4 (sN) / 2 (edge) level-2 adjacencies, state Up
show isis database verbose                   # SRv6 locator TLV per node
show isis srv6 locator                       # FRR >= 8.x; variants: 'show segment-routing srv6 locator',
                                             # 'show ip isis srv6 locator' depending on bundled FRR version
# BGP overlay
show bgp ipv6 summary                        # 7 neighbors, Established
show bgp ipv6 unicast                        # LAN prefixes 2001:db8:lan:1::/64 .. lan:3::/64 from edges
show bgp ipv6 unicast neighbors <lb6> advertised-routes / received-routes
# interfaces / routes
show interfaces ip                           # SONiC CLI; vtysh: 'show interface', 'show ip route', 'show ipv6 route'
show ip route 2001:db8:100:NN::/64           # IS-IS SRv6 locator routes
show ipv6 route                              # BGP + seg6 encap routes on edges: 'ip -6 route show encap seg6'
# SONiC databases (CONFIG_DB = redis DB 4, ASIC_DB = DB 1)
redis-cli -n 4 keys 'SRV6*'                  # SRv6 tables if configured via CONFIG_DB/YANG
redis-cli -n 4 hgetall 'SRV6_LOCATOR_TABLE|2001:db8:100:01::/64'   # CONFIG_DB locator (SONiC builds with SRv6 YANG)
redis-cli -n 4 hgetall 'SRV6_MY_SID_TABLE|2001:db8:100:01::1'      # CONFIG_DB End(uN) SID
redis-cli -n 1 hgetall 'SRV6_MY_SID_TABLE|2001:db8:100:01::1'      # ASIC_DB SAI-object form (SAI-VS support check, see §7)
redis-cli -n 4 keys 'INTERFACE|*'            # interface addresses from config_db.json
redis-cli -n 4 hgetall 'LOOPBACK_INTERFACE|Loopback0|2001:db8:lb::N/128'
redis-cli -n 1 keys '*SRV6*'                 # ASIC_DB SRv6 objects (SAI-VS support check, see §7)
redis-cli -n 0 keys 'ROUTE_TABLE:*'          # APP_DB routes programmed by FRR via fpmsyncd
# SRv6 data plane on edges
ip -6 route show encap seg6
ip -6 route get 2001:db8:lan:3::1            # shows seg6 encap with the segment list
```

End-to-end traffic tests from an edge:

```bash
docker exec -it clab-srv6-mesh-edge1 ping -6 -c3 2001:db8:lan:3::1      # via seg6 route (s2,s5)
docker exec -it clab-srv6-mesh-edge1 traceroute -6 2001:db8:lan:3::1    # hops show SIDs 2001:db8:100:NN::1
docker exec -it clab-srv6-mesh-edge1 ping -6 -c3 2001:db8:lan:2::1      # via seg6 route (s3,s4)
# remove a static seg6 route to fall back to the BGP-learned (End-SID encap) path:
docker exec -it clab-srv6-mesh-edge1 ip -6 route del 2001:db8:lan:3::/64 encap seg6 mode encap segs 2001:db8:100:02::1,2001:db8:100:05::1,2001:db8:100:13::1 dev eth2
```

## 7. Caveats (read before deploying)

1. **sonic-vs (SAI-VS) SRv6 support must be verified at deploy time.** After
   `clab deploy`, check `redis-cli -n 1 keys '*SRV6*'` (ASIC_DB SRv6 tables),
   `show srv6`-type commands in the SONiC CLI, and the SAI-VS feature set of the
   `docker-sonic-vs:latest` image. If the virtual switch has no SRv6 SAI support,
   use the **fallback**: replace `s1..s5` with `kind: frr` (image
   `frrouting/frr:latest`) nodes to validate the SRv6 **data plane**, while keeping
   the `sonic-vs` nodes for **config validation** (frr.conf/config_db.json apply and
   `show`/`redis-cli` checks are identical).
2. **FRR version**: the bundled FRR must support SRv6 (FRR >= 8.x; SONiC images
   ship FRR 8.x/9.x/10.x depending on release). The static-SID syntax used is the
   FRR >= 8.1 `segment-routing srv6` / `static-sids` form; if the daemon rejects it,
   use the per-locator form `locator LOC` / `prefix …` / `sid 2001:db8:100:NN::1 behavior end`
   (both are in the file comments). Check with `vtysh -c 'show version'`.
   `neighbor … encapsulation srv6` likewise requires FRR >= 8.1.
3. **config reload vs vtysh**: SONiC regenerates FRR's BGP config from CONFIG_DB
   (`bgpcfgd`) on `config load`/`config reload`. The lab drives IS-IS/SRv6/BGP-SRv6
   directly via `vtysh -f frr.conf`; re-apply after any `config reload`, or keep the
   `BGP_NEIGHBOR` entries in `config_db.json` and stop `bgpcfgd` if you want the
   vtysh config to stick.
4. **IS-IS is not configurable via CONFIG_DB** — it always comes from `frr.conf`/vtysh.
5. On edges, the seg6 encap routes need the underlay (IS-IS) to resolve the first
   segment; the `dev` in the route is the directly attached uplink used when the
   first segment is a directly connected node.
6. `2001:db8::/32` is documentation space — fine for a lab, never leak it.
