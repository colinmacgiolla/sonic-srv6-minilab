#!/usr/bin/env bash
# =============================================================================
# bootstrap-sonic.sh — configure s1..s5 (sonic-vs) of lab "srv6-mesh"
# Run on the containerlab host AFTER `clab deploy -t topology.clab.yml`:
#   cd . (the lab directory) && bash bootstrap-sonic.sh
#
# Verified against: docker-sonic-vs (SONiC.master.1250767-408ffc98c, SONiC OS 13,
# Debian 12) with bundled FRR 10.7.1.
#
# Applies, per node sN (N=1..5):
#   - Loopback0: 2001:db8:1b::N/128 + 10.255.0.N/32 (SONiC CLI)
#   - p2p /64s on Ethernet0/4/8/12/16/20 per the address plan (SONiC CLI)
#   - FRR 10.7 SRv6 in ZEBRA (segment-routing > srv6 > locators / static-sids):
#     locator 2001:db8:100:N::/64, static End(uN) SID 2001:db8:100:N::1/128
#   - IS-IS level-2 IPv6-only; isisd references the locator only
#     (`locator sN-loc`); the loopback is advertised via a passive
#     per-interface circuit: `interface Loopback0` → `ipv6 router isis 1` →
#     `isis passive` (FRR 10.7 removed the router-level `passive-interface`;
#     a bare `isis passive` fails YANG validation — mandatory area-tag in the
#     per-interface isis container, which only exists once the interface is
#     bound via `ip/ipv6 router isis <tag>`; verified on FRR 10.7.1 that the
#     passive circuit advertises the loopback /128 into the LSP — no
#     `redistribute ipv6 connected` needed)
#   - iBGP AS 65000, AFI/SAFI ipv6-unicast, full mesh over loopbacks
#   - best-effort SONiC-native SRv6 programming (`config srv6 ...`) when the
#     image ships it — otherwise T3 of TEST-PLAN.md documents the fallback.
#
# Error handling is deliberately tolerant (no `set -e`): several steps are
# expected to be re-runnable / may legitimately fail on some images (e.g.
# `config srv6` absent, daemons already running) and must not abort the run.
# =============================================================================
set -u

LAB=srv6-mesh

# ---- per-node p2p addressing (EthernetX = prefix) ----------------------------
declare -A P2P=(
  [s1]="Ethernet0 2001:db8:10:12::1/64 Ethernet4 2001:db8:10:13::1/64 Ethernet8 2001:db8:10:14::1/64 Ethernet12 2001:db8:10:15::1/64 Ethernet16 2001:db8:20:11::1/64 Ethernet20 2001:db8:20:13::1/64"
  [s2]="Ethernet0 2001:db8:10:12::2/64 Ethernet4 2001:db8:10:23::1/64 Ethernet8 2001:db8:10:24::1/64 Ethernet12 2001:db8:10:25::1/64 Ethernet16 2001:db8:20:21::1/64"
  [s3]="Ethernet0 2001:db8:10:13::2/64 Ethernet4 2001:db8:10:23::2/64 Ethernet8 2001:db8:10:34::1/64 Ethernet12 2001:db8:10:35::1/64 Ethernet16 2001:db8:20:32::1/64"
  [s4]="Ethernet0 2001:db8:10:14::2/64 Ethernet4 2001:db8:10:24::2/64 Ethernet8 2001:db8:10:34::2/64 Ethernet12 2001:db8:10:45::1/64 Ethernet16 2001:db8:20:42::1/64"
  [s5]="Ethernet0 2001:db8:10:15::2/64 Ethernet4 2001:db8:10:25::2/64 Ethernet8 2001:db8:10:35::2/64 Ethernet12 2001:db8:10:45::2/64 Ethernet16 2001:db8:20:53::1/64"
)

ALL_LO6="2001:db8:1b::1 2001:db8:1b::2 2001:db8:1b::3 2001:db8:1b::4 2001:db8:1b::5 2001:db8:1b:11::1 2001:db8:1b:12::1 2001:db8:1b:13::1"

for N in 1 2 3 4 5; do
  NODE=s$N
  C=clab-$LAB-$NODE
  echo "=== configuring $NODE ==="

  # make sure FRR daemons we need are running inside sonic-vs
  # (sonic-vs does not auto-start its bundled FRR daemons)
  for d in zebra bgpd isisd; do
    docker exec $C pgrep -x $d >/dev/null 2>&1 || docker exec -d $C /usr/lib/frr/$d -d || true
  done
  # IPv6 forwarding (SAI-VS data plane uses the kernel FIB)
  docker exec $C sysctl -w net.ipv6.conf.all.forwarding=1 >/dev/null 2>&1 || true

  # ---- L3 addressing via sonic-cli ------------------------------------------
  set -- ${P2P[$NODE]}
  while [ $# -ge 2 ]; do
    IFACE=$1; ADDR=$2; shift 2
    docker exec $C config interface startup "$IFACE" >/dev/null 2>&1 || true
    docker exec $C config interface ip add "$IFACE" "$ADDR" || echo "$NODE: ip add $IFACE $ADDR failed (may already exist)"
  done
  docker exec $C config interface ip add Loopback0 "2001:db8:1b::$N/128" || true
  docker exec $C config interface ip add Loopback0 "10.255.0.$N/32" || true

  # ---- SRv6 locator + static End(uN) SID in ZEBRA (FRR 10.7 syntax) ---------
  # NOTE: in FRR 10.x the SRv6 locators/static-sids live under zebra's
  # `segment-routing srv6` mode, NOT under `router isis`. Use the INLINE sid
  # form: with batched vtysh -c commands the multi-line
  # `sid X/128` -> `locator` -> `behavior` submode chain fails with
  # "% Command incomplete: sid ..." (each -c must stay in the mode it finds).
  # Also avoid any `interface sr0` line here: entering srv6 submode switches
  # the vtysh submode and breaks the lines that follow.
  docker exec $C vtysh \
    -c 'configure terminal' \
    -c 'segment-routing' \
    -c 'srv6' \
    -c 'locators' \
    -c "locator $NODE-loc" \
    -c "prefix 2001:db8:100:$N::/64" \
    -c 'static-sids' \
    -c "sid 2001:db8:100:$N::1/128 locator $NODE-loc behavior uN" \
    || echo "$NODE: WARNING - zebra SRv6 locator/SID config failed"

  # ---- IS-IS level-2, IPv6-only; locator reference ------------------------
  # NOTE: no `address-family ipv6` under `router isis` in FRR 10.7 (unknown
  # command — isisd is IPv6-native). Keep the router-isis block and the
  # interface bindings in SEPARATE vtysh calls: after `locator <name>` the
  # vtysh submode leaks into the following lines and swallows them.
  ISIS_CMDS=(-c 'configure terminal'
    -c 'router isis 1'
    -c "net 49.0000.0000.0000.000$N.00"
    -c 'is-type level-2'
    -c 'metric-style wide'
    -c 'log-adjacency-changes'
    -c 'segment-routing srv6'
    -c "locator $NODE-loc")
  docker exec $C vtysh "${ISIS_CMDS[@]}" \
    || echo "$NODE: WARNING - IS-IS router config failed"

  # ---- IS-IS interface bindings (separate vtysh call) ----------------------
  # Order matters: `isis passive` is only valid AFTER `ipv6 router isis 1`
  # bound the interface to the IS-IS instance (YANG mandatory area-tag).
  IF_CMDS=(-c 'configure terminal')
  IF_CMDS+=(-c 'interface Loopback0' -c 'ipv6 router isis 1' -c 'isis passive')
  for IFACE in $(echo ${P2P[$NODE]} | tr ' ' '\n' | grep '^Ethernet'); do
    IF_CMDS+=(-c "interface $IFACE" -c 'ipv6 router isis 1' -c 'isis circuit-type level-2')
  done
  docker exec $C vtysh "${IF_CMDS[@]}" \
    || echo "$NODE: WARNING - IS-IS interface config failed"

  # ---- iBGP AS 65000 over loopbacks, full mesh ------------------------------
  BGP_CMDS=(-c 'configure terminal'
    -c 'router bgp 65000'
    -c "bgp router-id 10.255.0.$N"
    -c 'no bgp ebgp-requires-policy'
    -c 'bgp bestpath as-path multipath-relax')
  for PEER in $ALL_LO6; do
    [ "$PEER" = "2001:db8:1b::$N" ] && continue
    BGP_CMDS+=(-c "neighbor $PEER remote-as 65000" -c "neighbor $PEER update-source Loopback0")
  done
  BGP_CMDS+=(-c 'address-family ipv6 unicast')
  for PEER in $ALL_LO6; do
    [ "$PEER" = "2001:db8:1b::$N" ] && continue
    BGP_CMDS+=(-c "neighbor $PEER activate")
  done
  docker exec $C vtysh "${BGP_CMDS[@]}" \
    || echo "$NODE: WARNING - BGP config failed"

  # ---- best-effort SONiC-native SRv6 programming (image-dependent) ----------
  docker exec $C bash -c "config srv6 locator $NODE-loc prefix 2001:db8:100:$N::/64" \
    && echo "$NODE: 'config srv6 locator' accepted" \
    || echo "$NODE: no 'config srv6' CLI in this image (see TEST-PLAN T3 caveat/fallback)"
  docker exec $C bash -c "config save -y" >/dev/null 2>&1 || true
done

echo "bootstrap-sonic.sh done. Verify with: docker exec clab-$LAB-s1 vtysh -c 'show isis adjacency'"
