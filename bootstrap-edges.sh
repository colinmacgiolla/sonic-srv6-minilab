#!/usr/bin/env bash
# =============================================================================
# bootstrap-edges.sh — configure edge1..edge3 (frrouting/frr) of lab "srv6-mesh"
# Run on the containerlab host AFTER `clab deploy -t topology.clab.yml`:
#   cd . (the lab directory) && bash bootstrap-edges.sh
#
# Verified against: custom frrouting/frr:latest built from debian:12-slim +
# deb.frrouting.org frr-10.7 (FRR 10.7.1). The stock frrouting/frr:latest
# image (FRR 8.4 on Alpine) has NO IS-IS SRv6 support and no apt-get — build
# the local image as described in README.md §1 / ISSUES.md.
#
# Per edge E (1..3), inside container clab-srv6-mesh-edgeE:
#   - install iproute2/ping/tcpdump/iperf3 via **apk** (Alpine-based image),
#     enable IPv6 forwarding
#   - set eth1/eth2 MTU to 9100 (sonic-vs ports are 9100; clab veths default
#     to 9500 — the mismatch kept IS-IS stuck in "Initializing")
#   - start zebra/isisd/bgpd if not already running
#   - Loopback0: 2001:db8:1b:1E::1/128 + 10.255.0.1E/32
#   - p2p /64s on eth1/eth2 via `ip -6 addr add` directly (mgmtd is not
#     running in the edge image, so `vtysh ipv6 address` does not stick —
#     use iproute2); LAN prefix on a dummy interface (lanE)
#   - FRR 10.7 SRv6: locator + static End(uN) SID in ZEBRA
#     (segment-routing > srv6 > locators / static-sids); isisd references the
#     locator only; the loopback is advertised via a passive per-interface
#     circuit (`interface lo` → `ipv6 router isis 1` → `isis passive`;
#     FRR 10.7 removed router-level `passive-interface`, and a bare
#     `isis passive` fails YANG validation — mandatory area-tag — unless the
#     interface is bound to IS-IS first; verified on FRR 10.7.1 that the
#     passive circuit advertises the loopback /128 into the LSP)
#   - iBGP AS 65000 (ipv6 unicast) full mesh over loopbacks; advertise LAN /64
#
# Error handling is deliberately tolerant (no `set -e`): daemon-start and
# tool-install steps are expected to fail when already done, and must not
# abort the run.
# =============================================================================
set -u

LAB=srv6-mesh
ALL_LO6="2001:db8:1b::1 2001:db8:1b::2 2001:db8:1b::3 2001:db8:1b::4 2001:db8:1b::5 2001:db8:1b:11::1 2001:db8:1b:12::1 2001:db8:1b:13::1"

# edge -> "ethX=addr/len ..." | LAN | NET | LO6 | LO4 | LOC | SID
declare -A EIF=(
  [edge1]="eth1 2001:db8:20:11::2/64 eth2 2001:db8:20:21::2/64"
  [edge2]="eth1 2001:db8:20:32::2/64 eth2 2001:db8:20:42::2/64"
  [edge3]="eth1 2001:db8:20:53::2/64 eth2 2001:db8:20:13::2/64"
)
declare -A ELAN=( [edge1]=2001:db8:1a:1:: [edge2]=2001:db8:1a:2:: [edge3]=2001:db8:1a:3:: )
declare -A ENET=( [edge1]=49.0000.0000.0000.0011.00 [edge2]=49.0000.0000.0000.0012.00 [edge3]=49.0000.0000.0000.0013.00 )
declare -A ELO6=( [edge1]=2001:db8:1b:11::1 [edge2]=2001:db8:1b:12::1 [edge3]=2001:db8:1b:13::1 )
declare -A ELO4=( [edge1]=10.255.0.11 [edge2]=10.255.0.12 [edge3]=10.255.0.13 )
declare -A ELOC=( [edge1]=2001:db8:100:11:: [edge2]=2001:db8:100:12:: [edge3]=2001:db8:100:13:: )
declare -A ESID=( [edge1]=2001:db8:100:11::1 [edge2]=2001:db8:100:12::1 [edge3]=2001:db8:100:13::1 )

for E in edge1 edge2 edge3; do
  C=clab-$LAB-$E
  echo "=== configuring $E ==="

  # tools: try apk (Alpine) first, then apt-get (Debian) — tolerate "already
  # installed" failures so re-runs don't abort
  docker exec $C sh -c 'apk add --no-cache iproute2 iputils-ping tcpdump iperf3 >/dev/null 2>&1' \
    || docker exec $C sh -c 'apt-get update -qq && apt-get install -y -qq --no-install-recommends iproute2 iputils-ping tcpdump iperf3 >/dev/null 2>&1' \
    || echo "$E: tool install failed or tools already present"
  docker exec $C sysctl -w net.ipv6.conf.all.forwarding=1 >/dev/null 2>&1 || true
  docker exec $C sh -c 'mkdir -p /var/run/frr && chown -R frr:frr /var/run/frr 2>/dev/null; pgrep -x zebra  >/dev/null || /usr/lib/frr/zebra -d' || true
  docker exec $C sh -c 'pgrep -x isisd   >/dev/null || /usr/lib/frr/isisd -d' || true
  docker exec $C sh -c 'pgrep -x bgpd    >/dev/null || /usr/lib/frr/bgpd -d' || true

  # MTU 9100 on the edge links: sonic-vs ports are 9100 while clab veths
  # default to 9500; the mismatch keeps IS-IS adjacencies stuck Initializing.
  for IF in eth1 eth2; do
    docker exec $C ip link set "$IF" mtu 9100 2>/dev/null || true
  done

  # sanity: SRv6-capable FRR (need >= 10.x for this syntax) and kernel seg6
  docker exec $C sh -c 'vtysh -c "show version" | head -2'
  docker exec $C sh -c 'ip -6 route add 2001:db8:dead::1/128 encap seg6 mode encap segs 2001:db8:dead::2 dev lo 2>/dev/null && ip -6 route del 2001:db8:dead::1/128 dev lo && echo "seg6 encap: OK" || echo "seg6 encap: NOT SUPPORTED (host kernel?)"'

  # ---- addressing via iproute2 (vtysh ipv6 address does not stick here) -----
  # Loopback0
  docker exec $C sh -c "ip -6 addr add ${ELO6[$E]}/128 dev lo 2>/dev/null || true; ip addr add ${ELO4[$E]}/32 dev lo 2>/dev/null || true"
  # p2p links
  set -- ${EIF[$E]}
  while [ $# -ge 2 ]; do
    IFACE=$1; ADDR=$2; shift 2
    docker exec $C sh -c "ip link set $IFACE up; ip -6 addr add $ADDR dev $IFACE 2>/dev/null || true"
  done
  # LAN dummy interface (traffic src/dst)
  docker exec $C sh -c "ip link add lan${E#edge} type dummy 2>/dev/null; ip link set lan${E#edge} up; ip -6 addr add ${ELAN[$E]}1/64 dev lan${E#edge} 2>/dev/null || true"

  # ---- FRR 10.7 config via vtysh ---------------------------------------------
  # SRv6 locator + static End(uN) SID go to ZEBRA (segment-routing > srv6);
  # isisd only references the locator. No `interface sr0` line: entering the
  # srv6 submode switches the vtysh submode and breaks the lines after it.
  # NOTE: each top-level block is closed with `end` + `configure terminal` —
  # otherwise the vtysh submode leaks (e.g. after `locator <name>` under
  # `segment-routing srv6`, a following `interface X` line gets swallowed into
  # the locator submode). The static SID uses the INLINE form
  # `sid X/128 locator L behavior uN` (multi-line submode chain fails with
  # "% Command incomplete: sid ...").
  CFG="configure terminal
ipv6 forwarding
segment-routing
 srv6
  locators
   locator $E-loc
    prefix ${ELOC[$E]}/64
  static-sids
   sid ${ESID[$E]}/128 locator $E-loc behavior uN
end
configure terminal
router isis 1
 net ${ENET[$E]}
 is-type level-2
 metric-style wide
 log-adjacency-changes
 segment-routing srv6
 locator $E-loc
end
configure terminal
interface lo
 ipv6 router isis 1
 isis passive
"
  # passive loopback circuit (advertises the loopback /128 into IS-IS;
  # `isis passive` must come AFTER `ipv6 router isis 1` — YANG mandatory
  # area-tag). NOTE: on the linux edge nodes the kernel loopback is `lo`
  # (FRR interface name `lo`), NOT `Loopback0` as on the SONiC nodes — the
  # passive circuit only forms on an interface that actually exists.
  set -- ${EIF[$E]}
  while [ $# -ge 2 ]; do
    IFACE=$1; ADDR=$2; shift 2
    CFG+="interface $IFACE
 ipv6 router isis 1
 isis circuit-type level-2
"
  done
  CFG+="end
configure terminal
router bgp 65000
 bgp router-id ${ELO4[$E]}
 no bgp ebgp-requires-policy
 bgp bestpath as-path multipath-relax
"
  for PEER in $ALL_LO6; do
    [ "$PEER" = "${ELO6[$E]}" ] && continue
    CFG+=" neighbor $PEER remote-as 65000
 neighbor $PEER update-source lo
"
  done
  CFG+=" address-family ipv6 unicast
  network ${ELAN[$E]}/64
"
  for PEER in $ALL_LO6; do
    [ "$PEER" = "${ELO6[$E]}" ] && continue
    CFG+="  neighbor $PEER activate
"
  done
  TMPF=$(mktemp)
  printf '%s\n' "$CFG" > "$TMPF"
  docker exec -i $C vtysh < "$TMPF" || echo "$E: WARNING - vtysh config apply reported errors"
  rm -f "$TMPF"
done

echo "bootstrap-edges.sh done. Verify: docker exec clab-$LAB-edge1 vtysh -c 'show isis adjacency'"
