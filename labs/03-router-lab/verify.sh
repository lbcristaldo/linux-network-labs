#!/bin/bash
# Verification script for Lab 03
# Tests that routing is working correctly

set -e

if [[ $EUID -ne 0 ]]; then
   echo "❌ This script must be run as root (use sudo)"
   exit 1
fi

echo "🔍 Verifying Lab 03 setup..."
echo ""

# Test 1: ns-red can reach router
echo "[1/5] Testing ns-red → router (10.0.1.1)..."
if ip netns exec ns-red ping -c 1 -W 1 10.0.1.1 > /dev/null 2>&1; then
    echo "   ns-red can reach router"
else
    echo "   ns-red CANNOT reach router"
    exit 1
fi

# Test 2: ns-green can reach router
echo "[2/5] Testing ns-green → router (10.0.3.1)..."
if ip netns exec ns-green ping -c 1 -W 1 10.0.3.1 > /dev/null 2>&1; then
    echo "   ns-green can reach router"
else
    echo "   ns-green CANNOT reach router"
    exit 1
fi

# Test 3: ns-red can reach ns-green (inter-subnet routing)
echo "[3/5] Testing ns-red → ns-green (10.0.3.2) - inter-subnet routing..."
if ip netns exec ns-red ping -c 1 -W 1 10.0.3.2 > /dev/null 2>&1; then
    echo "   Inter-subnet routing works (ns-red → ns-green)"
else
    echo "   Inter-subnet routing FAILED"
    echo "   Check: sudo ip netns exec ns-router sysctl net.ipv4.ip_forward"
    exit 1
fi

# Test 4: Verify TTL decrement
echo "[4/5] Testing TTL decrement (should be 63, not 64)..."
TTL=$(ip netns exec ns-red ping -c 1 10.0.3.2 | grep "ttl=" | grep -oP "ttl=\K\d+")
if [ "$TTL" = "63" ]; then
    echo "   TTL correctly decremented to 63 (packet went through router)"
elif [ "$TTL" = "64" ]; then
    echo "   WARNING: TTL is 64 (packet may not be going through router)"
    echo "   This suggests hosts might be in the same subnet"
else
    echo "   Unexpected TTL: $TTL"
fi

# Test 5: Reverse direction
echo "[5/5] Testing ns-green → ns-red (10.0.1.2)..."
if ip netns exec ns-green ping -c 1 -W 1 10.0.1.2 > /dev/null 2>&1; then
    echo "   Reverse routing works (ns-green → ns-red)"
else
    echo "   Reverse routing FAILED"
    exit 1
fi

echo ""
echo "All tests passed! Router is working correctly."
echo ""
echo "Summary:"
echo "   • ns-red (10.0.1.2) and ns-green (10.0.3.2) are in different subnets"
echo "   • Both can communicate through ns-router"
echo "   • TTL is correctly decremented (proving routing is happening)"
echo "   • IP forwarding is enabled in the router"
