#!/bin/bash
# seg6-routes.sh - edge1: explicit SRv6 segment-list routes (deterministic path tests)
# Lab srv6-mesh. Every segment is an End(uN) SID 2001:db8:100:<NN>::1
# (2001:db8:100:2::1 == 2001:db8:100:02::1 - IPv6 leading zeros are optional).
# 'segs' are listed in TRAVERSAL order: segs[0] = first hop, last seg = final
# destination SID; the kernel encodes them into the SRH in reverse (SRH[0] = last).
# Apply inside the container:
#   docker cp configs/edge1/seg6-routes.sh clab-srv6-mesh-edge1:/tmp/seg6-routes.sh
#   docker exec -it clab-srv6-mesh-edge1 bash /tmp/seg6-routes.sh
set -euo pipefail

# edge1 -> edge3 LAN via s2, s5 (design example)
#   dst 2001:db8:1a:3::/64   segs 2001:db8:100:02::1,2001:db8:100:05::1,2001:db8:100:13::1   dev eth2
ip -6 route replace 2001:db8:1a:3::/64 \
  encap seg6 mode encap segs 2001:db8:100:02::1,2001:db8:100:05::1,2001:db8:100:13::1 \
  dev eth2

# edge1 -> edge2 LAN via s3, s4 (design example)
#   dst 2001:db8:1a:2::/64   segs 2001:db8:100:03::1,2001:db8:100:04::1,2001:db8:100:12::1   dev eth1
ip -6 route replace 2001:db8:1a:2::/64 \
  encap seg6 mode encap segs 2001:db8:100:03::1,2001:db8:100:04::1,2001:db8:100:12::1 \
  dev eth1

# edge1 -> edge2 loopback via s4
#   dst 2001:db8:1b:12::1/128   segs 2001:db8:100:04::1,2001:db8:100:12::1   dev eth1
ip -6 route replace 2001:db8:1b:12::1/128 \
  encap seg6 mode encap segs 2001:db8:100:04::1,2001:db8:100:12::1 \
  dev eth1

# edge1 -> edge3 loopback via s5
#   dst 2001:db8:1b:13::1/128   segs 2001:db8:100:05::1,2001:db8:100:13::1   dev eth2
ip -6 route replace 2001:db8:1b:13::1/128 \
  encap seg6 mode encap segs 2001:db8:100:05::1,2001:db8:100:13::1 \
  dev eth2

# ---- verify -------------------------------------------------------------
ip -6 route show encap seg6
ip -6 route get 2001:db8:1a:3::1   # edge1 -> edge3 LAN via s2, s5 (design example)
ip -6 route get 2001:db8:1a:2::1   # edge1 -> edge2 LAN via s3, s4 (design example)
ip -6 route get 2001:db8:1b:12::1/128   # edge1 -> edge2 loopback via s4
ip -6 route get 2001:db8:1b:13::1/128   # edge1 -> edge3 loopback via s5

# ---- traffic tests ------------------------------------------------------
# ping -6 -c3 2001:db8:1a:<remote>::1        # ICMPv6 through the segment list
# traceroute -6 2001:db8:1a:<remote>::1      # hops show the SIDs (2001:db8:100:NN::1)

# NOTE: without these static seg6 routes, reachability to remote LANs comes from
# BGP (edges advertise 2001:db8:1a:E::/64; with 'neighbor ... encapsulation srv6'
# FRR installs the route SRv6-encapsulated with the egress node's End SID). The
# static seg6 routes above are more specific / override and pin the exact path.
# Delete one with:  ip -6 route del <dst> encap seg6 mode encap segs <segs> dev <eth>
