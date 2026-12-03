# SRv6 Full-Mesh Lab (`srv6-mesh`) — Executable Test Plan

- **Lab directory:** `$LAB_DIR/`
- **Topology file:** `topology.clab.yml` (authoritative design — node names, links, addresses are fixed)
- **Helper scripts:** `bootstrap-sonic.sh` (s1..s5), `bootstrap-edges.sh` (edge1..edge3)
- **Run everything from the containerlab host** (the machine running docker + clab):
  ```bash
  cd $LAB_DIR
  ```
- **Container names:** `clab-srv6-mesh-<node>` (e.g. `clab-srv6-mesh-s1`, `clab-srv6-mesh-edge1`)
- **SONiC access:** `docker exec -it clab-srv6-mesh-s1 bash` → `show …`, `config …`, `vtysh -c '…'`, `redis-cli -n 4 …`
  One-liner form used below: `docker exec clab-srv6-mesh-s1 vtysh -c 'show isis adjacency'`
- **FRR edge access:** `docker exec -it clab-srv6-mesh-edge1 vtysh` / `docker exec clab-srv6-mesh-edge1 bash -c 'ip -6 route …'`
- **Mgmt IP helper (host):**
  ```bash
  mgmt() { docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' "clab-srv6-mesh-$1"; }
  ```

### Test summary matrix

| Test | What it proves |
|------|----------------|
| T1 | Deploy + mgmt reachability of all 8 nodes |
| T2 | IS-IS L2 SRv6 adjacencies, locator/End(uN) SID advertisement |
| T3 | SRv6 SIDs programmed in ASIC_DB on sonic-vs (+ documented caveat/fallback) |
| T4 | Native IPv6 loopback reachability across the full mesh |
| T5 | SRv6-encap reachability edge1→all SIDs/edge loopbacks + tcpdump proof of outer DA = SID |
| T6 | Explicit segment-list path edge1→edge3 via s2→s5, verified per segment |
| T7 | ECMP / load distribution across the mesh (`show interfaces counters` deltas) |
| T8 | BGP overlay: LAN prefixes edge-to-edge over SRv6 transport (+ End.DT6 variant note) |
| T9 | Failure: s1 eth1 down → IS-IS reconvergence, alternate-path SID reachability, counter shift |
| T10 | Throughput edge1→edge3 over SRv6 encap (iperf3) |

---

## 0. Lab reference (authoritative design)

### 0.1 Nodes

| Node | Kind | Image | Role |
|------|------|-------|------|
| s1..s5 | sonic-vs | docker-sonic-vs:latest | SRv6 core/PE (SONiC + bundled FRR) |
| edge1..edge3 | linux | frrouting/frr:latest | FRR IS-IS SRv6 / BGP; iproute2 seg6 encap for traffic tests |

### 0.2 Links (16)

Full mesh s1..s5 (10): s1:eth1–s2:eth1, s1:eth2–s3:eth1, s1:eth3–s4:eth1, s1:eth4–s5:eth1,
s2:eth2–s3:eth1, s2:eth3–s4:eth1, s2:eth4–s5:eth1, s3:eth2–s4:eth1, s3:eth3–s5:eth1, s4:eth2–s5:eth1.
Edge links (6): edge1:eth1–s1:eth5, edge1:eth2–s2:eth5, edge2:eth1–s3:eth5, edge2:eth2–s4:eth5,
edge3:eth1–s5:eth5, edge3:eth2–s1:eth6.

Inside sonic-vs, clab `ethN` maps to: **eth1=Ethernet0, eth2=Ethernet4, eth3=Ethernet8,
eth4=Ethernet12, eth5=Ethernet16, eth6=Ethernet20**.

### 0.3 Address plan (2001:db8::/32 doc space; mgmt = clab default 172.20.20.0/24)

> **Hex-rendering note:** IPv6 hextets are hexadecimal. The design mnemonics `lb` and `lan`
> contain non-hex letters (`l`, `n`), so in actual configs they render as **`1b`** and **`1a`**:
> `2001:db8:lb::N/128` → `2001:db8:1b::N/128`; `2001:db8:lan:E::/64` → `2001:db8:1a:E::/64`.
> All commands below use the rendered form. `2001:db8:100:NN::/64` with NN=01..05 is identical to
> `2001:db8:100:N::/64` (leading zero in a hextet); commands use the short form.

**Loopbacks / router-id / SRv6 locators / SIDs**

| Node | Loopback0 IPv6 | Loopback0 IPv4 (router-id) | SRv6 locator | End(uN) SID | (opt. End.DT6) |
|------|----------------|----------------------------|--------------|-------------|----------------|
| s1 | 2001:db8:1b::1/128 | 10.255.0.1/32 | 2001:db8:100:1::/64 | 2001:db8:100:1::1/128 | 2001:db8:100:1::2/128 |
| s2 | 2001:db8:1b::2/128 | 10.255.0.2/32 | 2001:db8:100:2::/64 | 2001:db8:100:2::1/128 | 2001:db8:100:2::2/128 |
| s3 | 2001:db8:1b::3/128 | 10.255.0.3/32 | 2001:db8:100:3::/64 | 2001:db8:100:3::1/128 | 2001:db8:100:3::2/128 |
| s4 | 2001:db8:1b::4/128 | 10.255.0.4/32 | 2001:db8:100:4::/64 | 2001:db8:100:4::1/128 | 2001:db8:100:4::2/128 |
| s5 | 2001:db8:1b::5/128 | 10.255.0.5/32 | 2001:db8:100:5::/64 | 2001:db8:100:5::1/128 | 2001:db8:100:5::2/128 |
| edge1 | 2001:db8:1b:11::1/128 | 10.255.0.11/32 | 2001:db8:100:11::/64 | 2001:db8:100:11::1/128 | 2001:db8:100:11::2/128 |
| edge2 | 2001:db8:1b:12::1/128 | 10.255.0.12/32 | 2001:db8:100:12::/64 | 2001:db8:100:12::1/128 | 2001:db8:100:12::2/128 |
| edge3 | 2001:db8:1b:13::1/128 | 10.255.0.13/32 | 2001:db8:100:13::/64 | 2001:db8:100:13::1/128 | 2001:db8:100:13::2/128 |

IS-IS NETs: sN = `49.0000.0000.0000.000N.00` (N=1..5); edgeE = `49.0000.0000.0000.001E.00`.

**Mesh p2p links** — `2001:db8:10:XY::/64` for sX–sY (X<Y); sX side = `::1`, sY side = `::2`:

| Pair | Prefix | sX side (::1) | sY side (::2) |
|------|--------|---------------|---------------|
| 12 | 2001:db8:10:12::/64 | s1 eth1 (Ethernet0) | s2 eth1 (Ethernet0) |
| 13 | 2001:db8:10:13::/64 | s1 eth2 (Ethernet4) | s3 eth1 (Ethernet0) |
| 14 | 2001:db8:10:14::/64 | s1 eth3 (Ethernet8) | s4 eth1 (Ethernet0) |
| 15 | 2001:db8:10:15::/64 | s1 eth4 (Ethernet12) | s5 eth1 (Ethernet0) |
| 23 | 2001:db8:10:23::/64 | s2 eth2 (Ethernet4) | s3 eth2 (Ethernet4) |
| 24 | 2001:db8:10:24::/64 | s2 eth3 (Ethernet8) | s4 eth2 (Ethernet4) |
| 25 | 2001:db8:10:25::/64 | s2 eth4 (Ethernet12) | s5 eth2 (Ethernet4) |
| 34 | 2001:db8:10:34::/64 | s3 eth3 (Ethernet8) | s4 eth3 (Ethernet8) |
| 35 | 2001:db8:10:35::/64 | s3 eth4 (Ethernet12) | s5 eth3 (Ethernet8) |
| 45 | 2001:db8:10:45::/64 | s4 eth4 (Ethernet12) | s5 eth4 (Ethernet12) |

**Edge p2p links** — `2001:db8:20:SE::/64` (S=sonic num, E=edge num); SONiC side `::1`, edge side `::2`:

| Link | Prefix | SONiC side | Edge side |
|------|--------|------------|-----------|
| s1–edge1 | 2001:db8:20:11::/64 | s1 eth5 (Ethernet16) ::1 | edge1 eth1 ::2 |
| s2–edge1 | 2001:db8:20:21::/64 | s2 eth5 (Ethernet16) ::1 | edge1 eth2 ::2 |
| s3–edge2 | 2001:db8:20:32::/64 | s3 eth5 (Ethernet16) ::1 | edge2 eth1 ::2 |
| s4–edge2 | 2001:db8:20:42::/64 | s4 eth5 (Ethernet16) ::1 | edge2 eth2 ::2 |
| s5–edge3 | 2001:db8:20:53::/64 | s5 eth5 (Ethernet16) ::1 | edge3 eth1 ::2 |
| s1–edge3 | 2001:db8:20:13::/64 | s1 eth6 (Ethernet20) ::1 | edge3 eth2 ::2 |

**Edge LANs** (traffic src/dst; edge addr = `::1` on dummy iface `lanE`):
edge1 = `2001:db8:1a:1::/64`, edge2 = `2001:db8:1a:2::/64`, edge3 = `2001:db8:1a:3::/64`.

**Control plane:** underlay = IS-IS level-2, IPv6-only, SRv6 enabled (locator + End(uN) SID advertised);
overlay = iBGP AS 65000, AFI/SAFI 2/1 (ipv6 unicast) over loopbacks, full mesh among all 8 nodes,
SRv6 transport (next-hop End SID; optional End.DT6 `2001:db8:100:NN::2` for VPNv6).
Deterministic path tests use iproute2 static seg6 routes:
`ip -6 route add <dst> encap seg6 mode encap segs <sid1,sid2,...> dev <eth>`.

---

## 1. Prerequisites (host checks, before deploy)

```bash
clab version                 # containerlab installed
 docker version              # docker reachable

# Images — the naive pulls do NOT work on this host (see ISSUES.md):
#  - docker-sonic-vs:latest is not on Docker Hub; ghcr.io/sonic-net/sonic-vs is
#    DENIED; arm64-only mirrors fail on x86_64. Use the official Azure artifact:
curl -L -o docker-sonic-vs.gz \
  'https://artprodcus3.artifacts.visualstudio.com/Af91412a5-a906-4990-9d7c-f697b81fc04d/be1b070f-be15-4154-aade-b1d3bfb17054/_apis/artifact/cGlwZWxpbmVhcnRpZmFjdDovL21zc29uaWMvcHJvamVjdElkL2JlMWIwNzBmLWJlMTUtNDE1NC1hYWRlLWIxZDNiZmIxNzA1NC9idWlsZElkLzEyNTA3NjcvYXJ0aWZhY3ROYW1lL3NvbmljLWJ1aWxkaW1hZ2UudnM1/content?format=file&subpath=/target/docker-sonic-vs.gz'
gunzip docker-sonic-vs.gz && docker load -i docker-sonic-vs
docker tag docker-sonic-vs:latest docker-sonic-vs:latest   # verified: SONiC.master.1250767-408ffc98c
#  - stock frrouting/frr:latest is FRR 8.4 (Alpine, no IS-IS SRv6, no apt-get).
#    Build a local FRR 10.7.1 image (debian:12-slim + deb.frrouting.org frr-10.7
#    + iproute2/iputils-ping/tcpdump/iperf3) and retag:
docker build -t frrouting/frr:latest -f Dockerfile.frr .

# host kernel must support seg6 encap (edges use it in their own netns, same kernel):
ip -6 route add 2001:db8:dead::1/128 encap seg6 mode encap segs 2001:db8:dead::2 dev lo \
  && ip -6 route del 2001:db8:dead::1/128 dev lo && echo "SEG6-OK" \
  || echo "SEG6 NOT SUPPORTED -> SRv6 data-plane tests (T5-T10) cannot run"
```

Expected: `SEG6-OK`. If not supported, control-plane tests (T1–T4, T8 control part) still run;
data-plane tests must be skipped and the gap documented.

---

## 2. Bootstrap (required before T2..T10)

```bash
cd $LAB_DIR
clab deploy -t topology.clab.yml          # deploys srv6-mesh, mgmt 172.20.20.0/24
bash bootstrap-sonic.sh                    # L3 + IS-IS SRv6 + iBGP + (best-effort) config srv6 on s1..s5
bash bootstrap-edges.sh                    # tools + FRR IS-IS SRv6 + iBGP + LANs on edge1..edge3
```

`bootstrap-sonic.sh` per node sN: starts the bundled FRR daemons inside sonic-vs
(`docker exec -d <c> /usr/lib/frr/<d> -d` — sonic-vs does not auto-start them), then via the
SONiC CLI sets Loopback0 `2001:db8:1b::N/128` + `10.255.0.N/32` and the p2p /64s per §0.3;
via vtysh configures **zebra** SRv6 (FRR 10.7 syntax) `segment-routing` → `srv6` → `locators` →
`locator sN-loc` → `prefix 2001:db8:100:N::/64`, and `static-sids` →
`sid 2001:db8:100:N::1/128 locator sN-loc behavior uN`; **isisd** gets `router isis 1`
(net `49.0000.0000.0000.000N.00`, level-2, wide metrics, `segment-routing srv6`,
`locator sN-loc` — reference only) plus a passive loopback circuit —
`interface Loopback0` → `ipv6 router isis 1` → `isis passive` — which advertises the
loopback /128 into the LSP (FRR 10.7 removed router-level `passive-interface`; verified
that no `redistribute ipv6 connected` is needed);
`router bgp 65000` with iBGP to the other 7 loopbacks (`update-source Loopback0`,
`address-family ipv6 unicast`, `neighbor … activate`). It also tries SONiC-native
`config srv6 locator …` (see T3 caveat).
`bootstrap-edges.sh` does the equivalent on edge1..edge3 with FRR 10.7 vtysh syntax, plus:
installs iproute2/iputils-ping/tcpdump/iperf3 via **apk** (apt-get fallback), enables IPv6
forwarding, sets **MTU 9100 on eth1/eth2** (sonic-vs ports are 9100 vs clab veth 9500 —
the mismatch kept IS-IS stuck `Initializing`), addresses lo/eth1/eth2/lanE via
**`ip -6 addr add`** (mgmtd is not running in the edge image, so `vtysh ipv6 address` does
not stick), creates dummy `lanE` with the LAN /64, and advertises the LAN into BGP
(`network 2001:db8:1a:E::/64`). Both scripts use tolerant error handling (no `set -e`):
already-running daemons / already-installed tools are not fatal.

> **FRR version note (verified: FRR 10.7.1 everywhere):** the SRv6 locator/static-SID
> config lives in **zebra** (`segment-routing srv6` → `locators`/`static-sids`), NOT under
> `router isis` — isisd only references the locator. Avoid `interface sr0` in the same
> vtysh batch (it switches submode and breaks following lines). Check
> `docker exec clab-srv6-mesh-edge1 vtysh -c 'show version'`. Stock `frrouting/frr:latest`
> (FRR 8.4) cannot run this lab — build the FRR 10.7.1 image as in §1.
>
> **Issues encountered & fixed during the session** (full list in `ISSUES.md`):
> (1) docker-sonic-vs not pullable → load official Azure `docker-sonic-vs.gz` artifact;
> (2) stock frrouting/frr = FRR 8.4/Alpine, no IS-IS SRv6/apt-get → local FRR 10.7.1 image;
> (3) edge bootstrap assumed apt-get + `set -e` → apk-based install, direct vtysh, ip-based
> addressing, tolerant errors; (4) FRR 10.7 moved SRv6 locator/SID config into zebra;
> (5) vtysh `interface sr0` submode pitfall; (6) isisd 10.7 dropped router-level
> `passive-interface`, and a bare per-interface `isis passive` fails YANG validation
> (mandatory `area-tag` in the per-interface `isis` container, which only exists once
> the interface is bound to IS-IS) → either bind first (`ipv6 router isis 1` then
> `isis passive` under the interface, as in `configs/*/frr.conf` and the bootstrap
> scripts — verified to advertise the loopback /128 into the LSP with no
> `redistribute ipv6 connected` needed); (7) MTU 9100 vs 9500 → set 9100 on edge
> links; (8) sonic-vs FRR daemons not auto-running → start via `docker exec -d`; (9) SONiC
> interfaces addressed via SONiC CLI; (10) sonic-vs SAI-VS has no SRv6 SAI programming →
> End/uN decap on SONiC SIDs fails (T3 fallback).

---

## T1 — Deploy & management reachability

**Objective:** prove the lab deploys and every node is reachable on the clab mgmt network (172.20.20.0/24).

**Prerequisites:** §1 host checks done.

**Steps:**
```bash
cd $LAB_DIR
clab deploy -t topology.clab.yml
clab inspect -t topology.clab.yml                 # summary table: name/kind/state/IPv4 mgmt
clab inspect -t topology.clab.yml -a              # per-node details (mgmt IPv4/IPv6)
docker ps --filter name=clab-srv6-mesh --format '{{.Names}}\t{{.Status}}'

# from the host:
ping -c 2 "$(mgmt s1)"; ping -c 2 "$(mgmt edge3)"

# from s1 to every other node's mgmt IP:
for n in s2 s3 s4 s5 edge1 edge2 edge3; do
  ip=$(mgmt "$n"); echo -n "s1 -> $n ($ip): "
  docker exec clab-srv6-mesh-s1 ping -c 2 -W 1 "$ip" | tail -1
done

# SONiC is alive:
docker exec clab-srv6-mesh-s1 show version | head -5
docker exec clab-srv6-mesh-s1 show interfaces status | head -12
```

**Expected result:** 8 containers `clab-srv6-mesh-*` Up; `clab inspect` lists all with an IPv4 in
172.20.20.0/24; all pings 0% loss; `show version` prints SONiC version.

**Pass criteria:** 8/8 containers Up; every mgmt IP in 172.20.20.0/24; 7/7 mgmt pings from s1 with
0% loss; host can ping node mgmt IPs.

---

## T2 — IS-IS SRv6 adjacencies + locator/SID advertisement

**Objective:** prove IS-IS level-2 IPv6-only adjacencies form over all 16 links on all 8 nodes, and
that each node advertises its SRv6 locator and End(uN) SID.

**Prerequisites:** T1 pass; §2 bootstrap completed.

**Steps:**
```bash
# adjacency + SRv6 state on every node (SONiC via its bundled FRR, edges directly):
for n in s1 s2 s3 s4 s5 edge1 edge2 edge3; do
  echo "===== $n ====="
  docker exec clab-srv6-mesh-$n vtysh -c 'show isis adjacency'
  docker exec clab-srv6-mesh-$n vtysh -c 'show isis srv6 locator'
  docker exec clab-srv6-mesh-$n vtysh -c 'show isis srv6 database'
done

# full LSP database sanity on s1: all 8 system-IDs present, SRv6 locator/SID info in detail view
docker exec clab-srv6-mesh-s1 vtysh -c 'show isis database' | grep -E 'IS-IS|System'
docker exec clab-srv6-mesh-s1 vtysh -c 'show isis database detail' | grep -iE 'srv6|locator|2001:db8:100' | head -20
docker exec clab-srv6-mesh-s1 vtysh -c 'show ipv6 route isis' | head -20
```

**Expected result:** adjacencies Up, level-2: s1 has 6 (s2,s3,s4,s5,edge1,edge3); s2..s5 have 5 each;
edge1/edge2/edge3 have 2 each (32 adjacency endpoints = 2×16 links). `show isis srv6 locator` on node N
shows locator `2001:db8:100:NN::/64` with SID `2001:db8:100:NN::1` behavior **uN (End)**
(NN = 1..5 / 11..13). `show isis srv6 database` shows every node's locator/SID learned from all others.
`show ipv6 route isis` on s1 contains all remote loopbacks `2001:db8:1b::…` and p2p /64s.

**Pass criteria:** adjacency counts exactly as above, all state Up; each of the 8 nodes sees 8 locator
advertisements with the correct `2001:db8:100:NN::/64` + End(uN) SID; IS-IS IPv6 routes for all
loopbacks present on s1..s5 and edges.

---

## T3 — SRv6 SIDs programmed in ASIC_DB (sonic-vs caveat + fallback)

**Objective:** verify the End(uN) SIDs are programmed into the SONiC ASIC database on s1..s5.

**Prerequisites:** T1, T2 pass.

**Steps:**
```bash
for N in 1 2 3 4 5; do
  echo "===== s$N ====="
  docker exec clab-srv6-mesh-s$N redis-cli -n 4 dbsize
  docker exec clab-srv6-mesh-s$N redis-cli -n 4 --scan --pattern 'SRV6*'
  docker exec clab-srv6-mesh-s$N redis-cli -n 4 hgetall "SRV6_MY_SID|2001:db8:100:$N::1"
  docker exec clab-srv6-mesh-s$N redis-cli -n 4 hgetall "SRV6_SID_LIST|2001:db8:100:$N::1"
  docker exec clab-srv6-mesh-s$N redis-cli -n 4 hgetall "SRV6_SID_LIST|2001:db8:100:$N::1/128"   # key form may include /128
  docker exec clab-srv6-mesh-s$N show srv6 sid        2>/dev/null || echo "no 'show srv6' CLI"
  docker exec clab-srv6-mesh-s$N show srv6 locator    2>/dev/null || true
  docker exec clab-srv6-mesh-s$N bash -c 'config srv6 ?' 2>/dev/null | head -5 || echo "no 'config srv6' CLI"
done
```

**Expected result (full support):** `SRV6_MY_SID|2001:db8:100:N::1` exists with fields describing the
local End(uN) SID (behavior uN / decap), `SRV6_SID_LIST` contains the SIDs learned/advertised, and
`show srv6 sid` lists `2001:db8:100:N::1` (End, uN) on each sN.

**⚠ Documented sonic-vs caveat:** `sonic-vs` uses the SAI-VS (virtual switch) pipeline. SRv6 SAI
support (SRv6 SID tables in the ASIC DB, `show srv6 …`, `config srv6 …`) is **image-dependent and must
be verified at deploy time** as above. If the `SRV6*` keys are empty or the CLI is absent, sonic-vs
cannot decap its own End SIDs in the data plane — note this explicitly in the test report.

**Fallback if sonic-vs lacks SRv6 SAI support (per design):**
1. Control plane is unaffected: FRR `isisd` inside sonic-vs still advertises locator/SIDs (T2 passes).
2. SRv6 **transit** forwarding on s1..s5 is plain IPv6 forwarding of the outer DA and works on sonic-vs.
3. Only **End/uN decap on the SONiC SIDs** is affected. Validate the SRv6 data plane on the FRR edges
   instead: T5's edge-destination pings (`2001:db8:100:11/12/13::1`, edge loopbacks) are pure FRR and
   must pass; the pings to SONiC SIDs `2001:db8:100:1..5::1` are then marked *N/A on sonic-vs (SAI-VS)*.
4. Full data-plane fallback: redeploy s1..s5 with `kind: frr` (only the `kind`/`image` lines of
   `topology.clab.yml` change — names/links/addresses stay identical) to validate SRv6 end-to-end on
   FRR while keeping the sonic-vs runs for configuration/control-plane validation.

**Pass criteria:** either (a) `SRV6_MY_SID`/`SRV6_SID_LIST` contain `2001:db8:100:N::1` and
`show srv6 sid` lists it on all of s1..s5 → **PASS**; or (b) the caveat is confirmed (empty SRV6
tables / no `show srv6`) and fallback steps 1–4 are executed and recorded → **PASS (with caveat)**.

---

## T4 — Native IPv6 loopback reachability across the mesh

**Objective:** prove the IS-IS underlay carries all loopbacks; native IPv6 (no SRv6) works end-to-end.

**Prerequisites:** T1, T2 pass.

**Steps:**
```bash
# from s1 to all other loopbacks (native IPv6):
for t in 2001:db8:1b::2 2001:db8:1b::3 2001:db8:1b::4 2001:db8:1b::5 2001:db8:1b:11::1 2001:db8:1b:12::1 2001:db8:1b:13::1; do
  echo "== s1 -> $t"; docker exec clab-srv6-mesh-s1 ping -6 -c 3 -W 2 "$t" | tail -2
done

# routing table proof (IS-IS-learned loopbacks):
docker exec clab-srv6-mesh-s1 vtysh -c 'show ipv6 route isis' | grep 2001:db8:1b

# from edge1 to all 5 SONiC loopbacks (edge -> core):
for t in 2001:db8:1b::1 2001:db8:1b::2 2001:db8:1b::3 2001:db8:1b::4 2001:db8:1b::5; do
  echo "== edge1 -> $t"; docker exec clab-srv6-mesh-edge1 ping -6 -c 3 -W 2 "$t" | tail -2
done
docker exec clab-srv6-mesh-edge1 ip -6 route get 2001:db8:1b::3
```

**Expected result:** all pings 0% loss; `show ipv6 route isis` lists `2001:db8:1b::2..5, ::11..13/128`;
`ip -6 route get` from edge1 shows a path via eth1 or eth2 into the mesh.

**Pass criteria:** 7/7 pings from s1 and 5/5 from edge1 with 0% packet loss.

---

## T5 — SRv6-encap reachability from edge1 + tcpdump proof of encapsulation

**Objective:** from edge1, reach all 5 SONiC End SIDs and the edge2/edge3 loopbacks using iproute2
seg6 encap routes, and prove on the wire (tcpdump on intermediate node s2) that packets are SRv6
encapsulated with **outer IPv6 DA = active SID** (e.g. `2001:db8:100:2::1`).

**Prerequisites:** T2–T4 pass (T3 native SRv6 confirmed for the SONiC-SID pings; otherwise apply the
T3 fallback and use the edge SIDs/loopbacks for the pass decision).

**Steps:**
```bash
E=clab-srv6-mesh-edge1

# --- install seg6 routes on edge1: all 5 End SIDs + edge2/edge3 loopbacks ---
docker exec $E ip -6 route replace 2001:db8:100:1::1/128 encap seg6 mode encap segs 2001:db8:100:1::1 dev eth1
docker exec $E ip -6 route replace 2001:db8:100:2::1/128 encap seg6 mode encap segs 2001:db8:100:2::1 dev eth2
docker exec $E ip -6 route replace 2001:db8:100:3::1/128 encap seg6 mode encap segs 2001:db8:100:1::1,2001:db8:100:3::1 dev eth1
docker exec $E ip -6 route replace 2001:db8:100:4::1/128 encap seg6 mode encap segs 2001:db8:100:2::1,2001:db8:100:4::1 dev eth2
docker exec $E ip -6 route replace 2001:db8:100:5::1/128 encap seg6 mode encap segs 2001:db8:100:1::1,2001:db8:100:5::1 dev eth1
docker exec $E ip -6 route replace 2001:db8:1b:12::1/128 encap seg6 mode encap segs 2001:db8:100:2::1,2001:db8:100:12::1 dev eth2
docker exec $E ip -6 route replace 2001:db8:1b:13::1/128 encap seg6 mode encap segs 2001:db8:100:1::1,2001:db8:100:13::1 dev eth1
docker exec $E ip -6 route show | grep seg6
docker exec $E ip -6 route get 2001:db8:1b:12::1     # shows encap seg6 segs ...

# --- tcpdump on intermediate node s2 (its eth5 is the s2<->edge1 link) ---
docker exec clab-srv6-mesh-s2 sh -c 'command -v tcpdump >/dev/null || apt-get install -y -qq tcpdump' || true
docker exec clab-srv6-mesh-s2 timeout 30 tcpdump -i eth5 -nn -l \
  'ip6 and (dst 2001:db8:100:2::1 or dst 2001:db8:100:12::1)' > /tmp/t5_s2.txt 2>&1 &
sleep 1

# --- ping each destination over the SRv6-encap routes ---
for d in 2001:db8:100:1::1 2001:db8:100:2::1 2001:db8:100:3::1 2001:db8:100:4::1 2001:db8:100:5::1 2001:db8:1b:12::1 2001:db8:1b:13::1; do
  echo "== edge1 -> $d"; docker exec $E ping -6 -c 3 -W 2 "$d" | tail -2
done
wait
echo "===== tcpdump on s2 (eth5) ====="; cat /tmp/t5_s2.txt

# --- fallback capture point if sonic-vs tcpdump is unavailable: edge2 eth2 (s4<->edge2) ---
# docker exec clab-srv6-mesh-edge2 timeout 20 tcpdump -i eth2 -nn 'ip6 dst 2001:db8:100:12::1'
```

**Expected result:** `ip -6 route show` lists 7 `encap seg6 mode encap segs …` routes; all 7 pings
0% loss (SONiC-SID pings per T3 caveat). tcpdump on s2 eth5 shows lines like
`IP6 2001:db8:20:21::2 > 2001:db8:100:2::1: …` — i.e. **outer IPv6 destination = the active segment
`2001:db8:100:2::1`**, with an SRv6 routing header (tcpdump prints `srcrt`/`SRH` depending on version).
Pinging `2001:db8:1b:12::1` (edge2 loopback) via `segs 2001:db8:100:2::1,2001:db8:100:12::1` shows outer
DA `2001:db8:100:2::1` on s2–edge1; on s2's egress toward edge2 the outer DA is `2001:db8:100:12::1`.

**Pass criteria:** 7/7 seg6 routes installed and shown; 7/7 pings 0% loss (with T3 fallback rule);
tcpdump capture on s2 contains `> 2001:db8:100:2::1` (outer DA = End SID of s2) and a routing header —
this proves SRv6 encapsulation and SID-based forwarding, not native routing.

---

## T6 — Explicit segment-list path edge1 → edge3 via s2 → s5 → edge3

**Objective:** steer traffic along an explicit 3-segment list
`2001:db8:100:2::1, 2001:db8:100:5::1, 2001:db8:100:13::1` and verify segment-by-segment forwarding
with tcpdump on the s2→s5 and s5→edge3 links.

**Prerequisites:** T5 pass.

**Steps:**
```bash
E=clab-srv6-mesh-edge1
# explicit path: edge1 -> s2 -> s5 -> edge3 (dst = edge3 loopback)
docker exec $E ip -6 route replace 2001:db8:1b:13::1/128 encap seg6 mode encap \
  segs 2001:db8:100:2::1,2001:db8:100:5::1,2001:db8:100:13::1 dev eth2
docker exec $E ip -6 route get 2001:db8:1b:13::1

# captures: s2 eth5 (s2<->edge1, expect outer DA 100:2::1),
#            s2 eth4 (s2<->s5,     expect outer DA 100:5::1),
#            s5 eth5 (s5<->edge3,   expect outer DA 100:13::1)
docker exec clab-srv6-mesh-s2 timeout 30 tcpdump -i eth5 -nn -l 'ip6 dst 2001:db8:100:2::1'  > /tmp/t6_s2_eth5.txt 2>&1 &
docker exec clab-srv6-mesh-s2 timeout 30 tcpdump -i eth4 -nn -l 'ip6 dst 2001:db8:100:5::1'  > /tmp/t6_s2_eth4.txt 2>&1 &
docker exec clab-srv6-mesh-s5 timeout 30 tcpdump -i eth5 -nn -l 'ip6 dst 2001:db8:100:13::1' > /tmp/t6_s5_eth5.txt 2>&1 &
sleep 1

for i in 1 2 3 4 5; do docker exec $E ping -6 -c 1 -W 2 2001:db8:1b:13::1 >/dev/null; done
docker exec $E ping -6 -c 3 -W 2 2001:db8:1b:13::1 | tail -2
wait
echo "== s2 eth5 (edge1 leg) ==";  cat /tmp/t6_s2_eth5.txt
echo "== s2 eth4 (s2->s5 leg) =="; cat /tmp/t6_s2_eth4.txt
echo "== s5 eth5 (s5->edge3 leg) =="; cat /tmp/t6_s5_eth5.txt
```

**Expected result:** `ip -6 route get 2001:db8:1b:13::1` shows
`encap seg6 mode encap segs 2001:db8:100:2::1,2001:db8:100:5::1,2001:db8:100:13::1 dev eth2`.
Ping 0% loss. Captures show, respectively: outer DA `2001:db8:100:2::1` on s2 eth5;
outer DA `2001:db8:100:5::1` on s2 eth4 (after s2 processed segment 1); outer DA `2001:db8:100:13::1`
on s5 eth5 (after s5 processed segment 2). Each segment is consumed exactly at its owner (uN decap).

**Pass criteria:** ping 0% loss; all three captures non-empty with the expected outer DA per link
(`100:2::1` on s2-eth5, `100:5::1` on s2-eth4, `100:13::1` on s5-eth5) — proves the explicit
segment list was followed hop by hop.

---

## T7 — ECMP across the full mesh (counter deltas on s1 links)

**Objective:** show traffic is load-distributed across multiple seg6 paths, observed via
`show interfaces counters` deltas on s1 (and s2) links.

**Prerequisites:** T5 pass; iperf3 installed on edges (bootstrap).

**Steps:**
```bash
E=clab-srv6-mesh-edge1
snap() { docker exec "clab-srv6-mesh-$1" show interfaces counters | grep -E '^ *Ethernet(0|4|8|12|16|20) '; }
snap s1 > /tmp/s1_b.txt; snap s2 > /tmp/s2_b.txt

# --- Part A: two ECMP seg6 routes edge1->edge2 loopback (via s1 and via s2) ---
docker exec $E ip -6 route replace 2001:db8:1b:12::1/128 encap seg6 mode encap segs 2001:db8:100:1::1,2001:db8:100:12::1 dev eth1
docker exec $E ip -6 route append  2001:db8:1b:12::1/128 encap seg6 mode encap segs 2001:db8:100:2::1,2001:db8:100:12::1 dev eth2
docker exec $E ip -6 route show 2001:db8:1b:12::1          # both seg6 paths listed

docker exec -d clab-srv6-mesh-edge2 iperf3 -s -D -p 5201    # server on edge2
docker exec $E iperf3 -c 2001:db8:1b:12::1 -P 8 -t 15 -p 5201 | tail -6

snap s1 > /tmp/s1_a.txt; snap s2 > /tmp/s2_a.txt
echo "== s1 delta =="; diff /tmp/s1_b.txt /tmp/s1_a.txt
echo "== s2 delta =="; diff /tmp/s2_b.txt /tmp/s2_a.txt

# --- Part B: distinct explicit seg lists via different core links, measured on s1 ---
# via s3: edge1->s1->s3->edge2  (s1 egress = Ethernet4)
snap s1 > /tmp/s1_b.txt
docker exec $E ip -6 route replace 2001:db8:1b:12::1/128 encap seg6 mode encap segs 2001:db8:100:1::1,2001:db8:100:3::1,2001:db8:100:12::1 dev eth1
docker exec $E iperf3 -c 2001:db8:1b:12::1 -P 4 -t 10 -p 5201 >/dev/null
snap s1 > /tmp/s1_a.txt; echo "== via s3 (expect Ethernet4 delta) =="; diff /tmp/s1_b.txt /tmp/s1_a.txt

# via s4: edge1->s1->s4->edge2  (s1 egress = Ethernet8)
snap s1 > /tmp/s1_b.txt
docker exec $E ip -6 route replace 2001:db8:1b:12::1/128 encap seg6 mode encap segs 2001:db8:100:1::1,2001:db8:100:4::1,2001:db8:100:12::1 dev eth1
docker exec $E iperf3 -c 2001:db8:1b:12::1 -P 4 -t 10 -p 5201 >/dev/null
snap s1 > /tmp/s1_a.txt; echo "== via s4 (expect Ethernet8 delta) =="; diff /tmp/s1_b.txt /tmp/s1_a.txt
```

**Expected result:** Part A: `ip -6 route show` lists both seg6 paths (ECMP); during the 8-stream
iperf3 run, **both** s1 Ethernet16 (s1↔edge1) and s2 Ethernet16 (s2↔edge1) packet counters increase
(traffic split over edge1's two uplinks). Part B: with seg list via s3, only s1 **Ethernet4**
counter moves (Ethernet8 unchanged); with seg list via s4, only **Ethernet8** moves.

**Pass criteria:** Part A — RX/TX packet counters on s1:Ethernet16 **and** s2:Ethernet16 both increase
by > 1000 packets during the run (load distribution over both edge1 links). Part B — each explicit seg
list moves exactly the expected s1 link counter (Ethernet4 for via-s3, Ethernet8 for via-s4) and leaves
the other unchanged. (If kernel flow-hashing puts all 8 streams on one path in Part A, rerun with
`-P 16`; the Part B assertions are deterministic and are the primary pass criteria.)

---

## T8 — BGP overlay: LAN prefixes edge-to-edge over SRv6 transport

**Objective:** prove the iBGP AS 65000 full mesh (AFI/SAFI 2/1 over loopbacks) carries the edge LAN
prefixes to all nodes, and that edge-to-edge LAN traffic flows over SRv6 transport.

**Prerequisites:** T2, T4 pass; bootstrap advertised `network 2001:db8:1a:E::/64` on each edge.

**Steps:**
```bash
# --- control plane: all 7 iBGP sessions Established on every node ---
for n in s1 s2 s3 s4 s5 edge1 edge2 edge3; do
  echo "== $n =="; docker exec clab-srv6-mesh-$n vtysh -c 'show bgp ipv6 unicast summary' | grep -E 'Neighbor|2001:db8:1b'
done

# --- LAN prefixes visible on core with correct originator/next-hop ---
docker exec clab-srv6-mesh-s1 vtysh -c 'show bgp ipv6 unicast 2001:db8:1a:1::/64'
docker exec clab-srv6-mesh-s1 vtysh -c 'show bgp ipv6 unicast 2001:db8:1a:2::/64'
docker exec clab-srv6-mesh-s1 vtysh -c 'show bgp ipv6 unicast 2001:db8:1a:3::/64'
docker exec clab-srv6-mesh-s1 vtysh -c 'show bgp ipv6 unicast' | grep 2001:db8:1a

# --- data plane: edge-to-edge LAN pings over SRv6 seg6 routes ---
docker exec clab-srv6-mesh-edge1 ip -6 route replace 2001:db8:1a:2::/64 encap seg6 mode encap segs 2001:db8:100:2::1,2001:db8:100:12::1 dev eth2
docker exec clab-srv6-mesh-edge1 ip -6 route replace 2001:db8:1a:3::/64 encap seg6 mode encap segs 2001:db8:100:1::1,2001:db8:100:13::1 dev eth1
docker exec clab-srv6-mesh-edge2 ip -6 route replace 2001:db8:1a:1::/64 encap seg6 mode encap segs 2001:db8:100:3::1,2001:db8:100:11::1 dev eth1
docker exec clab-srv6-mesh-edge2 ip -6 route replace 2001:db8:1a:3::/64 encap seg6 mode encap segs 2001:db8:100:4::1,2001:db8:100:13::1 dev eth2
docker exec clab-srv6-mesh-edge3 ip -6 route replace 2001:db8:1a:1::/64 encap seg6 mode encap segs 2001:db8:100:5::1,2001:db8:100:11::1 dev eth1
docker exec clab-srv6-mesh-edge3 ip -6 route replace 2001:db8:1a:2::/64 encap seg6 mode encap segs 2001:db8:100:5::1,2001:db8:100:12::1 dev eth1

docker exec clab-srv6-mesh-edge1 ping -6 -c 3 2001:db8:1a:2::1 | tail -2   # edge1 -> edge2 LAN
docker exec clab-srv6-mesh-edge1 ping -6 -c 3 2001:db8:1a:3::1 | tail -2   # edge1 -> edge3 LAN
docker exec clab-srv6-mesh-edge2 ping -6 -c 3 2001:db8:1a:1::1 | tail -2   # edge2 -> edge1 LAN
docker exec clab-srv6-mesh-edge3 ping -6 -c 3 2001:db8:1a:1::1 | tail -2   # edge3 -> edge1 LAN
```

**Expected result:** `show bgp ipv6 unicast summary` on each of the 8 nodes shows 7 neighbors in
`Established` state (loopbacks `2001:db8:1b::*`). On s1, the three LAN prefixes
`2001:db8:1a:1::/64` (from 10.255.0.11, next-hop `2001:db8:1b:11::1`), `2001:db8:1a:2::/64`
(from 10.255.0.12, next-hop `2001:db8:1b:12::1`), `2001:db8:1a:3::/64` (from 10.255.0.13, next-hop
`2001:db8:1b:13::1`) are present. All edge-to-edge LAN pings 0% loss over the seg6 routes.

**Note on SRv6 transport in BGP:** FRR does not SRv6-encapsulate plain ipv6-unicast updates, so the
overlay's SRv6 transport is realized with the seg6 routes above (deterministic; keyed to the
BGP-learned prefixes), or — on images that support it — with the **End.DT6 VPNv6 variant**: program
`2001:db8:100:NN::2/128 behavior uDT6` (vrf) on each node, configure `address-family l3vpn ipv6 unicast`
under `router bgp 65000` with `neighbor <lo> activate`, per-node `rd`/`rt`, and verify with
`show bgp l3vpn ipv6 unicast` + VRF ping. If configured, record both variants in the report.

**Pass criteria:** 7/7 iBGP sessions Established on all 8 nodes; all three LAN /64s present in
`show bgp ipv6 unicast` on s1..s5 with correct originator router-id and loopback next-hop; 4/4
edge-to-edge LAN pings 0% loss over SRv6-encap routes.

---

## T9 — Failure test: s1 eth1 (s1–s2 link) down → reconvergence & alternate paths

**Objective:** kill one link and prove IS-IS reconverges, SIDs remain reachable via alternate paths,
and interface counters shift to the alternate links.

**Prerequisites:** T5/T6 pass (seg6 routes known-good).

**Steps:**
```bash
# baseline counters on s1
snap() { docker exec clab-srv6-mesh-s1 show interfaces counters | grep -E '^ *Ethernet(0|4|8|12|16|20) '; }
snap > /tmp/s1_base.txt

# --- fail the s1<->s2 link (s1 eth1) ---
docker exec clab-srv6-mesh-s1 ip link set eth1 down
sleep 15   # > IS-IS holdtime

docker exec clab-srv6-mesh-s1 vtysh -c 'show isis adjacency'      # s2 adjacency gone/Down
docker exec clab-srv6-mesh-s2 vtysh -c 'show isis adjacency'      # s1 adjacency gone/Down
docker exec clab-srv6-mesh-s1 vtysh -c 'show isis database' | grep -c '49.0000'   # all 8 sys-ids still present
docker exec clab-srv6-mesh-s1 vtysh -c 'show ipv6 route isis' | grep 2001:db8:1b::2  # s2 lo still reachable (via s3/s4/s5)

# --- re-run T5 subset from edge1 (paths must reconverge) ---
docker exec clab-srv6-mesh-edge1 ping -6 -c 3 2001:db8:100:2::1 | tail -2    # direct via s2: OK
docker exec clab-srv6-mesh-edge1 ping -6 -c 3 2001:db8:100:1::1 | tail -2    # s1 SID via alternate core path
docker exec clab-srv6-mesh-edge1 ping -6 -c 3 2001:db8:1b:12::1 | tail -2    # edge2 loopback

# --- re-run T6 with a seg list that avoids s1: edge1->s2->s5->edge3 (unchanged, must still work),
#     plus edge3->edge2 avoiding s1: edge3->s5->s2->edge2 ---
docker exec clab-srv6-mesh-edge1 ip -6 route replace 2001:db8:1b:13::1/128 encap seg6 mode encap \
  segs 2001:db8:100:2::1,2001:db8:100:5::1,2001:db8:100:13::1 dev eth2
docker exec clab-srv6-mesh-edge1 ping -6 -c 3 2001:db8:1b:13::1 | tail -2
docker exec clab-srv6-mesh-edge3 ip -6 route replace 2001:db8:1b:12::1/128 encap seg6 mode encap \
  segs 2001:db8:100:5::1,2001:db8:100:2::1,2001:db8:100:12::1 dev eth1
docker exec clab-srv6-mesh-edge3 ping -6 -c 3 2001:db8:1b:12::1 | tail -2

# --- counters: s1 Ethernet0 (the failed eth1) must be frozen, other s1 links must move ---
docker exec clab-srv6-mesh-edge1 ping -6 -c 200 2001:db8:1b:13::1 >/dev/null
snap > /tmp/s1_after.txt
echo "== s1 counter delta during failure =="; diff /tmp/s1_base.txt /tmp/s1_after.txt

# --- restore ---
docker exec clab-srv6-mesh-s1 ip link set eth1 up
sleep 15
docker exec clab-srv6-mesh-s1 vtysh -c 'show isis adjacency'      # s2 adjacency back Up
docker exec clab-srv6-mesh-edge1 ping -6 -c 3 2001:db8:100:2::1 | tail -2
```

(Alternative link-removal method: remove the host-side veth of the s1:eth1–s2:eth1 link, or use your
clab version's link-removal tooling; `docker exec … ip link set eth1 down` is the authoritative method here.)

**Expected result:** after the link down, s1↔s2 IS-IS adjacency goes Down within ~3× holdtime; all
other adjacencies stay Up; all 8 system-IDs remain in the LSP DB (s1 reachable via s3/s4/s5);
`show ipv6 route isis` on s1 still has `2001:db8:1b::2/128` via an alternate next-hop. All re-run
pings 0% loss. Counter diff: **Ethernet0 counters unchanged** (link down) while Ethernet4/8/12/16/20
increase. After `eth1 up`, adjacency returns to Up and pings stay green.

**Pass criteria:** IS-IS reconvergence observed (adjacency down then up, routes via alternate path);
5/5 re-run pings 0% loss (SONiC-SID ping per T3 fallback rule); s1 Ethernet0 counter delta = 0 while
at least one other s1 interface counter delta > 0 during failure; recovery confirmed after restore.

---

## T10 — Throughput edge1 → edge3 over SRv6 encap (iperf3)

**Objective:** measure TCP throughput edge1→edge3 (LAN-to-LAN) over an SRv6-encap explicit path.

**Prerequisites:** T5/T6 pass; iperf3 installed (bootstrap-edges.sh).

**Steps:**
```bash
# server on edge3 (LAN address)
docker exec -d clab-srv6-mesh-edge3 iperf3 -s -D -p 5201

# edge1 -> edge3 LAN over explicit SRv6 path edge1->s2->s5->edge3
docker exec clab-srv6-mesh-edge1 ip -6 route replace 2001:db8:1a:3::/64 encap seg6 mode encap \
  segs 2001:db8:100:2::1,2001:db8:100:5::1,2001:db8:100:13::1 dev eth2
docker exec clab-srv6-mesh-edge1 iperf3 -c 2001:db8:1a:3::1 -P 4 -t 20 -p 5201 | tail -12

# optional native-IPv6 baseline for comparison (no encap, via s1):
docker exec clab-srv6-mesh-edge1 ip -6 route replace 2001:db8:1a:3::/64 via 2001:db8:20:11::1 dev eth1
docker exec clab-srv6-mesh-edge1 iperf3 -c 2001:db8:1a:3::1 -P 4 -t 20 -p 5201 | tail -6

# restore the SRv6 route for repeatability
docker exec clab-srv6-mesh-edge1 ip -6 route replace 2001:db8:1a:3::/64 encap seg6 mode encap \
  segs 2001:db8:100:2::1,2001:db8:100:5::1,2001:db8:100:13::1 dev eth2
```

**Expected result:** the SRv6 run completes with ~0 retransmits and reports aggregate goodput
(containerlab veths typically achieve multi-Gbit/s; record the actual number). The native baseline is
similar (SRv6 encap adds only header overhead).

**Pass criteria:** iperf3 SRv6 run completes 20 s with 0 (or negligible) retransmits and measured
throughput ≥ 100 Mbit/s (sanity floor; record actual value); native baseline recorded for comparison.

---

## Cleanup

```bash
cd $LAB_DIR
clab destroy -t topology.clab.yml        # removes all 8 containers + the clab mgmt network
docker ps -a --filter name=clab-srv6-mesh --format '{{.Names}}'   # expect: empty
clab inspect -t topology.clab.yml                                   # expect: no nodes
ip link show | grep -i clab || echo "no clab host links left"        # mgmt bridge removed
```

**Pass criteria:** `clab destroy -t topology.clab.yml` exits 0; no `clab-srv6-mesh-*` containers remain;
no leftover clab bridges/links on the host. Lab can be re-created anytime with
`clab deploy -t topology.clab.yml` + the two bootstrap scripts.

---

## Appendix A — Caveats (from the authoritative design)

1. **sonic-vs (SAI-VS) SRv6 support must be verified at deploy time** — check ASIC_DB SRv6 tables
   (`redis-cli -n 4 --scan --pattern 'SRV6*'`, `hgetall SRV6_SID_LIST|…`, `hgetall SRV6_MY_SID|…`) and
   the `show srv6 …` CLI (T3). **Fallback if sonic-vs lacks SRv6 SAI support:** validate the SRv6 data
   plane on the FRR (`kind: linux`, frrouting/frr) nodes while keeping the sonic-vs nodes for
   configuration/control-plane validation; optionally redeploy s1..s5 as `kind: frr` (only kind/image
   change) for a full-FRR SRv6 data-plane run.
2. **FRR must be 10.7.x for this lab's config** (verified: FRR 10.7.1 bundled in
   sonic-vs and in the locally built edge image) — check
   `docker exec clab-srv6-mesh-edge1 vtysh -c 'show version'`. In FRR 10.x the SRv6
   locator/static-SID syntax lives in **zebra** (`segment-routing srv6` →
   `locators` / `static-sids` → `sid …/128 locator … behavior uN`); isisd only
   references the locator. Stock `frrouting/frr:latest` (FRR 8.4) has no IS-IS
   SRv6 and cannot run T2–T10 — see §1 / ISSUES.md.
3. **Host kernel seg6 support** is required for the edges' `encap seg6` routes (checked in §1).
4. **Hex-rendering note** (§0.3): design mnemonics `2001:db8:lb::…` / `2001:db8:lan:E::…` are rendered
   `2001:db8:1b::…` / `2001:db8:1a:E::…` in configs because hextets are hexadecimal.
5. SRv6 **transit** on sonic-vs is plain IPv6 forwarding of the outer DA and does not require SRv6 SAI
   support; only **End/uN decap at the SID owner** does (relevant for pings to `2001:db8:100:1..5::1`).
