#!/bin/bash
# Cleanup script for Lab 05: VXLAN Overlay Networks
#
# Deletes all namespaces and the underlay bridge.
# veth pairs are automatically deleted when namespaces are removed.

set -e

if [[ $EUID -ne 0 ]]; then
   echo "This script must be run as root (use sudo)"
   exit 1
fi

echo "Cleaning up Lab 05: VXLAN Overlay Networks..."
echo ""

# Delete pod namespaces
echo "[1/7] Deleting pod namespaces..."
ip netns del ns-pod-a1 2>/dev/null || true
ip netns del ns-pod-a2 2>/dev/null || true
ip netns del ns-pod-b1 2>/dev/null || true
ip netns del ns-pod-b2 2>/dev/null || true

# Delete host namespaces (this also removes vxlan interfaces)
echo "[2/7] Deleting host namespaces..."
ip netns del ns-host1 2>/dev/null || true
ip netns del ns-host2 2>/dev/null || true

# Delete underlay bridge
echo "[3/7] Deleting underlay bridge..."
ip link del br-underlay 2>/dev/null || true

# Clean up any remaining veth pairs (shouldn't be necessary but just in case)
echo "[4/7] Cleaning up any remaining veth interfaces..."
ip link del veth-h1-root 2>/dev/null || true
ip link del veth-h2-root 2>/dev/null || true

# Verify cleanup
echo "[5/7] Verifying cleanup..."
REMAINING_NS=$(ip netns list 2>/dev/null | grep -E "ns-host|ns-pod" || true)
if [ -z "$REMAINING_NS" ]; then
    echo "All lab namespaces removed"
else
    echo "Some namespaces remain:"
    echo "$REMAINING_NS"
fi

echo "[6/7] Checking for remaining veth interfaces..."
REMAINING_VETH=$(ip link show 2>/dev/null | grep -E "veth-[hab]" || true)
if [ -z "$REMAINING_VETH" ]; then
    echo "All veth interfaces removed"
else
    echo "Some veth interfaces remain (this is normal if created in deleted namespaces)"
fi

echo "[7/7] Checking for underlay bridge..."
REMAINING_BR=$(ip link show br-underlay 2>/dev/null || true)
if [ -z "$REMAINING_BR" ]; then
    echo "Underlay bridge removed"
else
    echo "Bridge still exists"
fi

echo ""
echo "Cleanup complete!"
echo ""
echo "Note: If you see Docker-related namespaces or interfaces,"
echo "those are from Docker and should NOT be deleted."
