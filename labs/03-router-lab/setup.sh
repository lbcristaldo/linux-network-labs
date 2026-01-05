#!/bin/bash
# Setup script for Lab 03: Router with IP Forwarding
#
# Creates a router namespace that connects two different subnets.
# Demonstrates IP forwarding, routing tables, and TTL decrement.

set -e

if [[ $EUID -ne 0 ]]; then
   echo "❌ This script must be run as root (use sudo)"
   exit 1
fi

echo "Setting up Lab 03: Router with IP Forwarding"
echo ""

echo "[1/12] Creating namespaces..."
ip netns add ns-red
ip netns add ns-green
ip netns add ns-router

echo "[2/12] Enabling loopback interfaces..."
ip netns exec ns-red ip link set lo up
ip netns exec ns-green ip link set lo up
ip netns exec ns-router ip link set lo up

echo "[3/12] Creating veth pair for ns-red (subnet 10.0.1.0/24)..."
ip link add veth-red type veth peer name veth-red-router

echo "[4/12] Moving interfaces to namespaces..."
ip link set veth-red netns ns-red
ip link set veth-red-router netns ns-router

echo "[5/12] Configuring subnet 10.0.1.0/24 (ns-red ↔ router)..."
ip netns exec ns-red ip addr add 10.0.1.2/24 dev veth-red
ip netns exec ns-router ip addr add 10.0.1.1/24 dev veth-red-router
ip netns exec ns-red ip link set veth-red up
ip netns exec ns-router ip link set veth-red-router up

echo "[6/12] Creating veth pair for ns-green (subnet 10.0.3.0/24)..."
ip link add veth-green type veth peer name veth-green-rt

echo "[7/12] Moving interfaces to namespaces..."
ip link set veth-green netns ns-green
ip link set veth-green-rt netns ns-router

echo "[8/12] Configuring subnet 10.0.3.0/24 (ns-green ↔ router)..."
ip netns exec ns-green ip addr add 10.0.3.2/24 dev veth-green
ip netns exec ns-router ip addr add 10.0.3.1/24 dev veth-green-rt
ip netns exec ns-green ip link set veth-green up
ip netns exec ns-router ip link set veth-green-rt up

echo "[9/12] Adding default gateways..."
ip netns exec ns-red ip route add default via 10.0.1.1
ip netns exec ns-green ip route add default via 10.0.3.1

echo "[10/12] Enabling IP forwarding in router..."
ip netns exec ns-router sysctl -w net.ipv4.ip_forward=1 > /dev/null

echo "[11/12] Verifying router configuration..."
echo "   Router interfaces:"
ip netns exec ns-router ip addr show | grep "inet " | grep -v "127.0.0.1"

echo "[12/12] Verifying routing tables..."
echo "   ns-red routes:"
ip netns exec ns-red ip route show | head -2

echo ""
echo "Lab setup complete!"
echo ""
echo "   Test inter-subnet routing:"
echo "   sudo ip netns exec ns-red ping -c 4 10.0.3.2"
echo "   # Look for ttl=63 (proves packet went through router)"
echo ""
echo "   sudo ip netns exec ns-green ping -c 4 10.0.1.2"
echo ""
echo "   Explore:"
echo "   sudo ip netns exec ns-router ip route show           # Router's routing table"
echo "   sudo ip netns exec ns-red traceroute 10.0.3.2       # See the hop"
echo ""
echo "   Debugging experiments:"
echo "   # See packet flow through router:"
echo "   sudo ip netns exec ns-router tcpdump -i veth-red-router -n icmp"
echo "   sudo ip netns exec ns-router tcpdump -i veth-green-rt -n icmp"
echo ""
echo "   # Disable IP forwarding and see it break:"
echo "   sudo ip netns exec ns-router sysctl -w net.ipv4.ip_forward=0"
echo "   sudo ip netns exec ns-red ping -c 2 10.0.3.2  # Will timeout"
echo "" 
echo "   Cleanup:"
echo "   sudo ./cleanup.sh"


