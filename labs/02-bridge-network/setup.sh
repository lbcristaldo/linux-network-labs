#!/bin/bash
# Setup script for Lab 02: Bridge Network
#
# Creates a bridge (virtual switch) and connects three namespaces to it.
# All namespaces can communicate with each other through the bridge.

set -e

if [[ $EUID -ne 0 ]]; then
   echo "❌ This script must be run as root (use sudo)"
   exit 1
fi

echo "Setting up Lab 02: Bridge Network"
echo ""

echo "[1/11] Creating namespaces..."
ip netns add ns-red
ip netns add ns-blue
ip netns add ns-green

echo "[2/11] Enabling loopback interfaces..."
ip netns exec ns-red ip link set lo up
ip netns exec ns-blue ip link set lo up
ip netns exec ns-green ip link set lo up

echo "[3/11] Creating bridge br0..."
ip link add br0 type bridge

echo "[4/11] Creating veth pair for ns-red..."
ip link add veth-red type veth peer name veth-red-br
ip link set veth-red netns ns-red
ip link set veth-red-br master br0

echo "[5/11] Configuring ns-red..."
ip netns exec ns-red ip addr add 10.0.2.1/24 dev veth-red
ip netns exec ns-red ip link set veth-red up
ip link set veth-red-br up

echo "[6/11] Creating veth pair for ns-blue..."
ip link add veth-blue type veth peer name veth-blue-br
ip link set veth-blue netns ns-blue
ip link set veth-blue-br master br0

echo "[7/11] Configuring ns-blue..."
ip netns exec ns-blue ip addr add 10.0.2.2/24 dev veth-blue
ip netns exec ns-blue ip link set veth-blue up
ip link set veth-blue-br up

echo "[8/11] Creating veth pair for ns-green..."
ip link add veth-green type veth peer name veth-green-br
ip link set veth-green netns ns-green
ip link set veth-green-br master br0

echo "[9/11] Configuring ns-green..."
ip netns exec ns-green ip addr add 10.0.2.3/24 dev veth-green
ip netns exec ns-green ip link set veth-green up
ip link set veth-green-br up

echo "[10/11] Bringing up bridge..."
ip link set br0 up

echo "[11/11] Verifying bridge configuration..."
bridge link show

echo ""
echo "Lab setup complete!"
echo ""
echo "   Test connectivity:"
echo "   sudo ip netns exec ns-red ping -c 2 10.0.2.2    # red → blue"
echo "   sudo ip netns exec ns-red ping -c 2 10.0.2.3    # red → green"
echo "   sudo ip netns exec ns-blue ping -c 2 10.0.2.3   # blue → green"
echo ""
echo "   Explore:"
echo "   bridge fdb show br br0                          # MAC learning table"
echo "   sudo ip netns exec ns-red ip neigh show         # ARP cache"
echo ""
echo "   Cleanup:"
echo "   sudo ./cleanup.sh"
