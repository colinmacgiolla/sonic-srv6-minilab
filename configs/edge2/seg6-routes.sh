#!/bin/bash
# seg6-routes.sh - edge2: explicit SRv6 segment-list routes (deterministic path tests)
# Lab srv6-mesh. Every segment is an End(uN) SID 2001:db8:100:<NN>::1
# (2001:db8:100:2::1 == 2001:db8:100:02::1 - IPv6 leading zeros are optional).
# 'segs' are listed in TRAVERSAL order: segs[0] = first hop, last seg = final
# destination SID; the kernel encodes them into the SRH in reverse (SRH[0] = last).
# Apply inside the container:
#   docker cp configs/edge2/seg6-routes.sh clab-srv6-mesh-edge2:/tmp/seg6-routes.sh
#   docker exec -it clab-srv6-mesh-edge2 bash /tmp/seg6-routes.sh
set -euo pipefail

# edge2 -> edge1 LAN via s3, s1
#   dst 2001:db8:1a:1::/64   segs 2001:db8:100:03::1,2001:db8:100:01::1,2001:db8:100:11::1   dev eth1
ip -6 route replace 2001:db8:1a:1::/64 \
  encap seg6 mode encap segs 2001:db8:100:03::1,2001:db8:100:01::1,2001:db8:100:11::1 \
  dev eth1

# edge2 -> edge3 LAN via s4, s5
#   dst 2001:db8:1a:3::/64   segs 2001:db8:100:04::1,2001:db8:100:05::1,2001:db8:100:13::1   dev eth2
ip -6 route replace 2001:db8:1a:3::/64 \
  encap seg6 mode encap segs 2001:db8:100:04::1,2001:db8:100:05::1,2001:db8:100:13::1 \
  dev eth2

# edge2 -> edge1 loopback via s3
#   dst 2001:db8:1b:11::1/128   segs 2001:db8:100:03::1,2001:db8:100:11::1   dev eth1
ip -6 route replace 2001:db8:1b:11::1/128 \
  encap seg6 mode encap segs 2001:db8:100:03::1,2001:db8:100:11::1 \
  dev eth1

# edge2 -> edge3 loopback via s4
#   dst 2001:db8:1b:13::1/128   segs 2001:db8:100:04::1,2001:db8:100:13::1   dev eth2
ip -6 route replace 2001:db8:1b:13::1/128 \
  encap seg6 mode encap segs 2001:db8:100:04::1,2001:db8:100:13::1 \
  dev eth2

# ---- verify -------------------------------------------------------------
ip -6 route show encap seg6
ip -6 route get 2001:db8:1a:1::1   # edge2 -> edge1 LAN via s3, s1
ip -6 route get 2001:db8:1a:3::1   # edge2 -> edge3 LAN via s4, s5
ip -6 route get 2001:db8:1b:11::1/128   # edge2 -> edge1 loopback via s3
ip -6 route get 2001:db8:1b:13::1/128   # edge2 -> edge3 loopback via s4

# ---- traffic tests ------------------------------------------------------
# ping -6 -c3 2001:db8:1a:<remote>::1        # ICMPv6 through the segment list
# traceroute -6 2001:db8:1a:<remote>::1      # hops show the SIDs (2001:db8:100:NN::1)

# NOTE: without these static seg6 routes, reachability to remote LANs comes from
# BGP (edges advertise 2001:db8:1a:E::/64; with 'neighbor ... encapsulation srv6'
# FRR installs the route SRv6-encapsulated with the egress node's End SID). The
# static seg6 routes above are more specific / override and pin the exact path.
# Delete one with:  ip -6 route del <dst> encap seg6 mode encap segs <segs> dev <eth>
