# srv6-mesh — SRv6 full-mesh lab on containerlab + SONiC + FRR

Full-mesh SRv6 lab: **`s1..s5`** are SONiC (`sonic-vs`) underlay/PE nodes,
**`edge1..edge3`** are Linux/FRR (`frrouting/frr`) dual-homed edges.
Underlay = IS-IS level-2, IPv6-only, SRv6 (locator + End(uN) SID per node).
Overlay = iBGP AS 65000, AFI/SAFI 2/1 (IPv6 unicast), full mesh over loopbacks,
SRv6 transport. Deterministic path tests use iproute2 static seg6 routes.

```
            ┌───────── full mesh (10 links) ─────────┐
   edge1 ── s1 ────────────────┐                      │
    │  ──── s2 ────────────────┼── s3 ── edge2       │
    │        │                  │   │                │
    └────────┘                  └── s4 ──┘           │
                             edge3 ── s5 ──┘
```
(see `topology.clab.yml` for the exact 16 links; render with
`sudo clab graph -t topology.clab.yml`)

| file | purpose |
|---|---|
| `topology.clab.yml` | containerlab topology (deployable as-is) |
| `bootstrap-sonic.sh` | **verified** post-deploy config for s1..s5 (SONiC CLI addressing + FRR 10.7 SRv6/IS-IS/BGP) |
| `bootstrap-edges.sh` | **verified** post-deploy config for edge1..edge3 (tools, MTU 9100, iproute2 addressing, FRR 10.7) |
| `TEST-PLAN.md` | executable test plan T1–T10 (incl. issue/fix notes) |
| `ISSUES.md` | issues encountered on this host + fixes (deviations from the original plan) |
| `configs/sN/` | per-SONiC-node: `config_db.json` (ConfigDB fragment), `srv6.json` (SRV6_MY_* tables), `frr.conf` (bundled-FRR IS-IS/BGP/SRv6) |
| `configs/edgeN/` | per-edge: `frr.conf` + `daemons` (bind-mounted to `/etc/frr`), `seg6-routes.sh` (iproute2 seg6 static routes) |

Inside `sonic-vs`, clab `ethN` maps to `Ethernet((N-1)*4)`:
`eth1=Ethernet0, eth2=Ethernet4, eth3=Ethernet8, eth4=Ethernet12, eth5=Ethernet16, eth6=Ethernet20`.

## 1. Prerequisites

- Linux host with **Docker** Engine (20.10+; root/sudo access required).
- **containerlab**: `curl -sL https://get.containerlab.dev | sudo bash`  → check `clab version`
- Images (see "Issues encountered / deviations" below for why the obvious
  pulls do NOT work on this host):
  ```bash
  # SONiC: docker-sonic-vs:latest is not on Docker Hub and
  # ghcr.io/sonic-net/sonic-vs is DENIED; use the official Azure build
  # artifact and tag it locally:
  curl -L -o docker-sonic-vs.gz \
    'https://artprodcus3.artifacts.visualstudio.com/Af91412a5-a906-4990-9d7c-f697b81fc04d/be1b070f-be15-4154-aade-b1d3bfb17054/_apis/artifact/cGlwZWxpbmVhcnRpZmFjdDovL21zc29uaWMvcHJvamVjdElkL2JlMWIwNzBmLWJlMTUtNDE1NC1hYWRlLWIxZDNiZmIxNzA1NC9idWlsZElkLzEyNTA3NjcvYXJ0aWZhY3ROYW1lL3NvbmljLWJ1aWxkaW1hZ2UudnM1/content?format=file&subpath=/target/docker-sonic-vs.gz'
  gunzip docker-sonic-vs.gz && docker load -i docker-sonic-vs
  docker tag docker-sonic-vs:latest docker-sonic-vs:latest   # ensure the tag exists
  # (verified image: SONiC.master.1250767-408ffc98c, SONiC OS 13, Debian 12,
  #  bundled FRR 10.7.1)

  # Edges: stock frrouting/frr:latest is FRR 8.4 on Alpine 3.16 — no IS-IS
  # SRv6, no apt-get. Build a local FRR 10.7.1 image and retag it:
  #   Dockerfile: FROM debian:12-slim
  #     RUN apt-get update && apt-get install -y curl gnupg iproute2 iputils-ping tcpdump iperf3 \
  #      && curl -s https://deb.frrouting.org/frr/keys.asc | apt-key add - \
  #      && echo "deb https://deb.frrouting.org/frr $(lsb_release -s -c) frr-10.7" > /etc/apt/sources.list.d/frr.list \
  #      && apt-get update && apt-get install -y frr frr-pythontools
  docker build -t frrouting/frr:latest -f Dockerfile.frr .
  ```
- Resources: 8 containers ≈ 10–12 GB RAM (5× sonic-vs at ~2 GB each, 3× FRR at
  ~0.3 GB), ≥ 4 vCPU and ~10 GB free disk. See §6.

## 2. Deploy

```bash
cd $LAB_DIR
sudo clab deploy -t topology.clab.yml
bash bootstrap-sonic.sh        # L3 + FRR 10.7 SRv6 (zebra) + IS-IS + iBGP on s1..s5
bash bootstrap-edges.sh        # tools + MTU 9100 + addressing + FRR 10.7 SRv6 + iBGP on edge1..edge3
```

The default containerlab management network is kept: IPv4 `172.20.20.0/24`,
`eth0` of every node. Container names are `clab-srv6-mesh-<node>`.
sonic-vs nodes take 1–3 min to boot fully (SwSS/syncd); FRR edges are up in seconds.

**The two bootstrap scripts are the verified, working configuration path** (see
§4 for the alternative `configs/` fragments). They encode everything learned in
the session — FRR 10.7 SRv6 syntax, daemon startup inside sonic-vs, MTU 9100 on
edge links, iproute2 addressing on edges — so a fresh `clab deploy` + the two
scripts reproduces the verified state:

- **FRR 10.7 SRv6 syntax** (this is the part that differs from older FRR docs):
  locators and static SIDs are configured in **zebra**, not in isisd:
  ```
  segment-routing
   srv6
    locators
     locator sN-loc
      prefix 2001:db8:100:N::/64
    static-sids
     sid 2001:db8:100:N::1/128
      locator sN-loc
      behavior uN
  ```
  `isisd` only *references* the locator (`segment-routing srv6` + `locator sN-loc`
  under `router isis 1`). Do not put `interface sr0` in the same vtysh batch —
  it switches the submode and breaks the lines that follow.
- **sonic-vs does not auto-start its bundled FRR daemons**: the script starts
  `zebra`/`bgpd`/`isisd` via `docker exec -d <c> /usr/lib/frr/<d> -d` when missing.
- **FRR 10.7 removed the router-level `passive-interface`** in isisd, and a
  bare per-interface `isis passive` fails YANG validation: the per-interface
  `isis` container only exists once the interface is bound to IS-IS, and its
  `area-tag` is mandatory. Correct ordering: `ip router isis <tag>` /
  `ipv6 router isis <tag>` on the interface first, then `isis passive`
  (verified on FRR 10.7.1: the passive circuit advertises the loopback /128
  into the LSP — no `redistribute ipv6 connected` needed). The bootstrap
  scripts and `configs/*/frr.conf` use this passive per-interface form.
- **MTU**: sonic-vs ports are 9100 while clab veths default to 9500 — the
  mismatch kept IS-IS stuck in `Initializing`. The edge script sets
  `ip link set eth1/eth2 mtu 9100`.
- **Edge addressing via iproute2**: `mgmtd` is not running in the edge image, so
  `vtysh ipv6 address …` does not stick; the script uses `ip -6 addr add`.
- **Edge tool install via `apk`** (with an `apt-get` fallback; the script
  tolerates "already installed" so re-runs don't abort).
- **Batched-vtysh pitfalls on FRR 10.7** (fixed in the bootstrap scripts): use
  the inline SID form `sid 2001:db8:100:N::1/128 locator sN-loc behavior uN`
  (the multi-line `static-sids` submode chain fails with `% Command
  incomplete`); do NOT put `address-family ipv6` under `router isis`
  (unknown command in 10.7); and keep the `router isis` block and the
  `interface …` stanzas in **separate** vtysh calls — after `locator <name>`
  the submode leaks and swallows following `interface` lines.
- **Edge loopback is `lo`, not `Loopback0`**: on the linux edge nodes the
  passive IS-IS circuit must be configured on `interface lo`
  (`ipv6 router isis 1` then `isis passive`); only the SONiC nodes have a
  `Loopback0` interface.

## 3. Inspect / connect

```bash
sudo clab inspect -t topology.clab.yml          # name, container, image, kind, mgmt IP, state
sudo clab inspect -t topology.clab.yml --all    # full table incl. data interfaces

# SONiC nodes: SSH (clab injects host keys; default creds admin/admin if prompted)
ssh admin@clab-srv6-mesh-s1
# or a shell / SONiC CLI / FRR CLI directly:
docker exec -it clab-srv6-mesh-s1 bash
docker exec -it clab-srv6-mesh-s1 show interfaces status     # SONiC CLI
docker exec -it clab-srv6-mesh-s1 sudo vtysh                 # bundled FRR

# FRR edge nodes:
docker exec -it clab-srv6-mesh-edge1 vtysh
docker exec -it clab-srv6-mesh-edge1 bash        # iproute2 / ping / tcpdump
```

## 4. Alternative: applying the per-node configs under `configs/`

> The `bootstrap-*.sh` scripts in §2 are the verified primary path. The
> bind-mounted fragments below are kept for reference / manual application;
> note that `configs/*/frr.conf` still uses pre-10.7 FRR syntax and must be
> translated to the zebra `segment-routing srv6` form (see §2) before use with
> FRR 10.7.1.

`topology.clab.yml` bind-mounts each `configs/<node>/` into the container at
`/configs` (read-only). Edges additionally mount `frr.conf`/`daemons` straight
into `/etc/frr`, so **FRR boots fully configured — no post-boot step needed**:

```bash
docker exec -it clab-srv6-mesh-edge1 vtysh -c 'show running-config' | head -30
```

For the SONiC nodes, apply the fragments after deploy (sonic-vs keeps its
factory mgmt config; `sonic-cfggen --write-to-db` *merges* the JSON into the
running CONFIG_DB):

```bash
for n in s1 s2 s3 s4 s5; do
  C=clab-srv6-mesh-$n
  # 1) ConfigDB fragment: PORT admin-up, p2p + Loopback0 addresses, BGP_NEIGHBOR full mesh (AS 65000)
  docker exec -it $C sonic-cfggen -j /configs/config_db.json --write-to-db
  # 2) bundled FRR: IS-IS L2 IPv6-only + SRv6 locator/End SID + iBGP (mirrors the ConfigDB values)
  docker exec -it $C sudo vtysh -f /configs/frr.conf
  # 3) optional SONiC-native SRv6 tables — only if this image ships SRv6 YANG (see §7):
  docker exec -it $C sonic-cfggen -j /configs/srv6.json --write-to-db || echo "$n: no SRV6_* tables in this build"
  docker exec -it $C config save -y        # persist to /etc/sonic/config_db.json
done
```

- `configs/sN/config_db.json` — `DEVICE_METADATA` (bgp_asn 65000), `PORT`
  (admin up), `INTERFACE` (all p2p /64s), `LOOPBACK_INTERFACE`
  (`2001:db8:lb::N/128` + `10.255.0.N/32`), `BGP_NEIGHBOR` (the other 7 loopbacks).
- `configs/sN/frr.conf` — FRR config for the SONiC node: SRv6 locator
  `2001:db8:100:0N::/64` + End(uN) SID `2001:db8:100:0N::1/128`, IS-IS
  `49.0000.0000.0000.000N.00` level-2, iBGP 65000 ipv6-unicast full mesh.
  Make sure `isisd` is running inside sonic-vs: `docker exec $C pgrep -x isisd`
  (if not: `docker exec -d $C /usr/lib/frr/isisd -d`).
- `configs/sN/srv6.json` — `SRV6_MY_LOCATORS` / `SRV6_MY_SIDS` (uN + optional
  uDT6 `...::2`); apply only when `redis-cli -n 4 keys 'SRV6*'` shows support.
- `configs/edgeN/seg6-routes.sh` — deterministic SRv6 path tests (iproute2):
  ```bash
  docker exec -it clab-srv6-mesh-edge1 bash /configs/seg6-routes.sh
  ```
  e.g. `ip -6 route replace 2001:db8:lan:3::/64 encap seg6 mode encap segs \
  2001:db8:100:02::1,2001:db8:100:05::1,2001:db8:100:13::1 dev eth2`

## 5. Address plan (quick reference)

| node | Loopback0 | locator / End(uN) SID | p2p links |
|---|---|---|---|
| s1..s5 | `2001:db8:lb::N/128`, `10.255.0.N/32` | `2001:db8:100:0N::/64`, SID `...::1` | mesh `2001:db8:10:XY::/64` (sX `::1`, sY `::2`) |
| edge1..3 | `2001:db8:lb:1E::1/128`, `10.255.0.1E/32` | `2001:db8:100:1E::/64`, SID `...::1` | `2001:db8:20:SE::/64` (SONiC `::1`, edge `::2`) |
| edge LANs | — | — | `2001:db8:lan:E::/64` on edgeE (`::1`), advertised into BGP |

Mesh pairs: 12,13,14,15,23,24,25,34,35,45 → `2001:db8:10:12::/64` … `2001:db8:10:45::/64`.
Edge links: `20:11, 20:21, 20:32, 20:42, 20:53, 20:13` → `2001:db8:20:11::/64` etc.
IS-IS NETs: sN `49.0000.0000.0000.000N.00`, edgeE `49.0000.0000.0000.001E.00`.

## 6. Resource sizing

- 8 containers: 5× `docker-sonic-vs` (~1.5–2 GB RAM each) + 3× `frrouting/frr`
  (~0.2–0.3 GB each) ⇒ **plan ≥ 16 GB RAM and ≥ 4 vCPU free** on the host
  (raise Docker Desktop limits if used). Images ≈ 2–4 GB disk each.
- sonic-vs boots slowly; give it 2–3 min before `show`/`vtysh` queries.
- To run a smaller lab, comment out nodes/links in `topology.clab.yml`
  (keep the design's names/addresses when you re-enable them).

## 7. Verify the control plane & SRv6

```bash
# underlay (FRR edges, and bundled FRR on sonic):
docker exec -it clab-srv6-mesh-edge1 vtysh -c 'show isis adjacency'
docker exec -it clab-srv6-mesh-edge1 vtysh -c 'show segment-routing srv6 locator'
docker exec -it clab-srv6-mesh-s1   sudo vtysh -c 'show isis adjacency'
# overlay:
docker exec -it clab-srv6-mesh-edge1 vtysh -c 'show bgp ipv6 unicast summary'
docker exec -it clab-srv6-mesh-s1   sudo vtysh -c 'show bgp ipv6 unicast summary'
docker exec -it clab-srv6-mesh-s1   show bgp ipv6 unicast summary      # SONiC CLI view
# SONiC-native SRv6 (if supported by the image):
docker exec -it clab-srv6-mesh-s1 show srv6
docker exec -it clab-srv6-mesh-s1 redis-cli -n 4 keys 'SRV6*'
docker exec -it clab-srv6-mesh-s1 redis-cli -n 1 keys 'SRV6*'           # ASIC_DB
# data plane (edge1 -> edge3 LAN via s2,s5, after seg6-routes.sh):
docker exec -it clab-srv6-mesh-edge1 ip -6 route get 2001:db8:lan:3::1
docker exec -it clab-srv6-mesh-edge1 ping -6 -c3 2001:db8:lan:3::1
docker exec -it clab-srv6-mesh-edge1 traceroute -6 2001:db8:lan:3::1    # hops = SIDs
```

### Caveats (SRv6 support must be verified at deploy time)

- **sonic-vs (SAI-VS)**: SRv6 SAI support is image-dependent — verify with
  `show srv6` and ASIC_DB SRV6 tables (`redis-cli -n 1 keys 'SRV6*'`). If the
  image lacks SRv6 SAI support, keep sonic-vs for *config* validation and use
  `kind: frr` nodes to validate the SRv6 *data plane* (fallback per design).
- **FRR**: this lab is verified with **FRR 10.7.1** (bundled in the SONiC image
  and in the locally built edge image). Stock `frrouting/frr:latest` (FRR 8.4)
  has no IS-IS SRv6 — do not use it. In FRR 10.x the SRv6 locator/static-SID
  config lives in **zebra** (`segment-routing` → `srv6` → `locators` /
  `static-sids` → `sid <SID>/128 locator <name> behavior uN`); isisd only
  references the locator. Check `vtysh -c 'show version'` on the edges.
  SONiC pins `2001:db8:100:NN::1` via the bootstrap scripts (and via
  `SRV6_MY_SIDS` in `configs/sN/srv6.json` when the image supports it) — for
  deterministic tests use the SIDs shown by `show segment-routing srv6 locator`
  / `show srv6` per node.
- **Verified result caveat (sonic-vs SAI-VS)**: the ASIC_DB `SRV6*` tables stay
  empty on this sonic-vs build, so **End/uN decap on SONiC SIDs does not work in
  the data plane** (seg6 ping via `2001:db8:100:1::1` fails). IS-IS/BGP/SRv6
  control plane, transit forwarding and the FRR-edge data plane all work
  (see TEST-PLAN.md T3/T5 for the fallback rules).

## 8. Issues encountered / deviations from the original plan

Full list in `ISSUES.md`; summary of what actually happened on this host
(Docker Engine 29.4.3, containerlab 0.83.0, kernel 7.0.0-44-generic) and how
each issue was fixed:

1. **docker-sonic-vs:latest is not pullable** — not on Docker Hub,
   `ghcr.io/sonic-net/sonic-vs` returns DENIED, and the arm64-only mirror fails
   with "exec format error" on x86_64. **Fix:** load the official Azure build
   artifact `docker-sonic-vs.gz` (`docker load`) and tag it
   `docker-sonic-vs:latest` (verified: SONiC.master.1250767-408ffc98c).
2. **stock `frrouting/frr:latest` is FRR 8.4 on Alpine 3.16** — no IS-IS SRv6,
   no `show isis adjacency`, no `apt-get`. **Fix:** build a local image from
   `debian:12-slim` + `deb.frrouting.org` `frr-10.7` (FRR 10.7.1) + iproute2 /
   iputils-ping / tcpdump / iperf3 and retag it `frrouting/frr:latest`.
3. **bootstrap-edges.sh assumed apt-get and `set -e`** — failed when daemons
   were already running. **Fix:** `apk` (with `apt-get` fallback) tool install,
   vtysh config applied directly, addresses via `ip -6 addr add` (mgmtd is not
   running in the edge image, so `vtysh ipv6 address` did not stick), and
   tolerant error handling (no `set -e` traps on expected failures).
4. **FRR 10.7 SRv6 syntax moved**: SRv6 locators/static-SIDs are configured in
   **zebra** (`segment-routing` → `srv6` → `locators` → `locator NAME` →
   `prefix X::/64`; `static-sids` → `sid SID/128 locator NAME behavior uN`);
   isisd only references the locator (`segment-routing srv6` + `locator NAME`).
5. **vtysh submode pitfall**: `interface sr0` under the srv6 mode switches the
   submode and breaks the lines that follow — avoid it in batched configs.
6. **isisd 10.7 removed router-level `passive-interface`**, and a bare
   per-interface `isis passive` fails YANG validation on SONiC (the
   per-interface `isis` container has a mandatory `area-tag` and only exists
   once the interface is IS-IS-enabled). **Fix:** bind the interface first —
   `ipv6 router isis 1` then `isis passive` under `interface Loopback0` (as
   in `configs/*/frr.conf` and the bootstrap scripts; verified to advertise
   the loopback /128 into IS-IS without any `redistribute connected`).
7. **MTU mismatch**: sonic-vs ports are 9100, clab veths 9500 — IS-IS stayed
   stuck in `Initializing`. **Fix:** `ip link set eth1/eth2 mtu 9100` on edges.
8. **sonic-vs does not auto-start its bundled FRR daemons**. **Fix:** start
   them with `docker exec -d <c> /usr/lib/frr/<d> -d` (done by
   bootstrap-sonic.sh).
9. **SONiC interfaces addressed via the SONiC CLI** (`config interface ip add`).
10. **sonic-vs SAI-VS lacks SRv6 SAI programming** (ASIC_DB `SRV6*` empty):
    End/uN decap on SONiC SIDs fails in the data plane; transit + control plane
    are fine (TEST-PLAN.md T3 documents the fallback).

Verified end state after the fixes: IS-IS L2 adjacencies Up on all 8 nodes
(s1=6, s2..s5=5, edges=2 each), SRv6 locators Up with static End(uN) SID `::1`,
BGP AS 65000 ipv6-unicast 7/7 Established everywhere, 0% loss pings across all
loopbacks and edge LANs.

## 9. Destroy

```bash
sudo clab destroy -t topology.clab.yml
```
