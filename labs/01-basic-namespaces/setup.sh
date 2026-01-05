#!/bin/bash
# Setup script for Lab 01: Basic Network Namespaces
# 
# This script creates two isolated network namespaces and connects them
# using a veth pair (virtual ethernet cable). It demonstrates the most
# basic unit of network isolation in Linux.

set -e  # Exit immediately if any command fails

# Check if running as root
if [[ $EUID -ne 0 ]]; then
   echo "❌ This script must be run as root (use sudo)"
   echo "   Network namespaces require CAP_SYS_ADMIN capability"
   exit 1
fi

echo "Setting up Lab 01: Basic Network Namespaces"
echo ""

# Step 1: Create two network namespaces
echo "[1/6] Creating namespaces ns-red and ns-blue..."
ip netns add ns-red
ip netns add ns-blue

# Step 2: Enable loopback interfaces in each namespace
# Without this, processes inside the namespace can't even reach localhost
echo "[2/6] Enabling loopback interfaces..."
ip netns exec ns-red ip link set lo up
ip netns exec ns-blue ip link set lo up

# Step 3: Create a veth pair (virtual ethernet cable)
# This creates two interfaces that are connected like the two ends of a cable
echo "[3/6] Creating veth pair (veth-red <--> veth-blue)..."
ip link add veth-red type veth peer name veth-blue

# Step 4: Move each end of the cable into its respective namespace
echo "[4/6] Moving interfaces to namespaces..."
ip link set veth-red netns ns-red
ip link set veth-blue netns ns-blue

# Step 5: Assign IP addresses
# We're using the 10.0.1.0/24 subnet for this lab
echo "[5/6] Assigning IP addresses..."
ip netns exec ns-red ip addr add 10.0.1.1/24 dev veth-red
ip netns exec ns-blue ip addr add 10.0.1.2/24 dev veth-blue

# Step 6: Bring the interfaces up
# Interfaces start in DOWN state by default for safety
echo "[6/6] Bringing interfaces up..."
ip netns exec ns-red ip link set veth-red up
ip netns exec ns-blue ip link set veth-blue up

echo ""
echo "   Lab setup complete!"
echo ""
echo "   Quick tests you can run:"
echo "   sudo ip netns exec ns-red ping -c 3 10.0.1.2"
echo "   sudo ip netns exec ns-blue ping -c 3 10.0.1.1"
echo ""
echo "   Explore the setup:"
echo "   sudo ip netns exec ns-red ip addr show"
echo "   sudo ip netns exec ns-red ip route show"
echo "   sudo ip netns exec ns-red ip neigh show"
echo ""
echo "   Cleanup when done:"
echo "   sudo ./cleanup.sh"
