# ISSUES.md — issues encountered in the srv6-lab session, and their fixes

Environment where these were hit and verified fixed:
Linux x86_64 host, kernel 7.0.0-44-generic, Docker Engine 29.4.3,
containerlab 0.83.0. SONiC image: official Azure artifact `docker-sonic-vs.gz`
(SONiC.master.1250767-408ffc98c, SONiC OS 13, Debian 12.15, bundled FRR 10.7.1).
Edge image: custom `frrouting/frr:latest` built from `debian:12-slim` +
`deb.frrouting.org` `frr-10.7` (FRR 10.7.1) + iproute2/iputils-ping/tcpdump/iperf3.

| # | Issue | Fix (as implemented in `bootstrap-sonic.sh` / `bootstrap-edges.sh` / docs) |
|---|-------|-----------------------------------------------------------------------------|
| 1 | `docker-sonic-vs:latest` not on Docker Hub; `ghcr.io/sonic-net/sonic-vs` DENIED; `ghcr.io/mestery/docker-sonic-vs` arm64-only → "exec format error" on x86_64 | Load the official Azure build artifact and tag it: `curl -L -o docker-sonic-vs.gz 'https://artprodcus3.artifacts.visualstudio.com/Af91412a5-a906-4990-9d7c-f697b81fc04d/be1b070f-be15-4154-aade-b1d3bfb17054/_apis/artifact/cGlwZWxpbmVhcnRpZmFjdDovL21zc29uaWMvcHJvamVjdElkL2JlMWIwNzBmLWJlMTUtNDE1NC1hYWRlLWIxZDNiZmIxNzA1NC9idWlsZElkLzEyNTA3NjcvYXJ0aWZhY3ROYW1lL3NvbmljLWJ1aWxkaW1hZ2UudnM1/content?format=file&subpath=/target/docker-sonic-vs.gz'` → `gunzip` → `docker load -i docker-sonic-vs` → tag `docker-sonic-vs:latest` |
| 2 | Stock `frrouting/frr:latest` = FRR 8.4 on Alpine 3.16: no IS-IS SRv6, no `show isis adjacency`, no `apt-get` | Build a local image from `debian:12-slim` + `deb.frrouting.org` `frr-10.7` (FRR 10.7.1) + iproute2/iputils-ping/tcpdump/iperf3; retag `frrouting/frr:latest` |
| 3 | `bootstrap-edges.sh` assumed `apt-get` and `set -e` → failed when daemons already running | `apk` tool install (with `apt-get` fallback), FRR config applied directly via `vtysh`, addresses via `ip -6 addr add` (mgmtd not running in the edge image, so `vtysh ipv6 address` did not stick), tolerant error handling (no `set -e` traps on expected failures) |
| 4 | FRR 10.7 moved SRv6 locator/static-SID config out of isisd | Configure locators/SIDs in **zebra**: `segment-routing` → `srv6` → `locators` → `locator NAME` → `prefix X::/64`; `static-sids` → `sid SID/128 locator NAME behavior uN`. isisd: `segment-routing srv6` + `locator NAME` (reference only) |
| 5 | vtysh submode pitfall: `interface sr0` under the srv6 mode switches submode and breaks the lines that follow | Avoid `interface sr0` in batched vtysh configs |
| 6 | isisd 10.7 removed router-level `passive-interface`; per-interface `isis passive` fails YANG validation on SONiC (mandatory area-tag) | `redistribute ipv6 connected level-2 metric 10` under `router isis 1` |
| 7 | MTU mismatch: sonic-vs ports 9100 vs clab veth 9500 → IS-IS adjacencies stuck in `Initializing` | `ip link set eth1/eth2 mtu 9100` on the edge nodes |
| 8 | sonic-vs does not auto-start its bundled FRR daemons | Start them explicitly: `docker exec -d <container> /usr/lib/frr/<daemon> -d` (zebra, bgpd, isisd) |
| 9 | SONiC interface addressing must go through the SONiC CLI | `config interface ip add <iface> <addr>` on s1..s5 (Loopback0 + p2p /64s) |
| 10 | sonic-vs (SAI-VS) lacks SRv6 SAI programming: ASIC_DB `SRV6*` tables stay empty → End/uN decap on SONiC SIDs fails in the data plane (seg6 ping via `2001:db8:100:1::1` fails) | Documented caveat: control plane + transit forwarding on sonic-vs are fine; validate SRv6 data plane on the FRR edges (TEST-PLAN.md T3 fallback / T5 rules) |

## Verified end state after all fixes

- IS-IS L2 adjacencies Up on all 8 nodes: s1 = 6, s2..s5 = 5 each,
  edge1/edge2/edge3 = 2 each (2 × 16 links).
- SRv6 locators Up on all 8 nodes; static End(uN) SID `…::1` present; End.X
  dynamic; SRv6 TLVs in the IS-IS LSP database.
- BGP AS 65000, AFI/SAFI ipv6-unicast: 7/7 sessions Established on all 8 nodes;
  LAN prefixes `2001:db8:1a:1..3::/64` present in BGP tables everywhere.
- Pings 0% loss: s1 → all loopbacks; edge1 → edge2/edge3 LANs; edge3 → edge1 LAN.
