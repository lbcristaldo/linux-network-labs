#!/bin/bash
# Verification script for Lab 05: VXLAN Overlay Networks
# Tests that VXLAN overlay networking is working correctly

set -e

# Colores
GREEN='\033[0;32m'
RED='\033[0;31m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

if [[ $EUID -ne 0 ]]; then
   echo -e "${RED} This script must be run as root (use sudo)${NC}"
   exit 1
fi

echo -e "${BLUE} Verifying Lab 05: VXLAN Overlay Networks${NC}"
echo ""

FAILED=0

# ============================================================================
# Test 1: Underlay connectivity
# ============================================================================
echo -n "[1/10] Testing underlay network (192.168.100.0/24)... "
if ip netns exec ns-host1 ping -c 1 -W 1 192.168.100.2 > /dev/null 2>&1; then
    echo -e "${GREEN} PASS${NC}"
else
    echo -e "${RED} FAIL${NC}"
    FAILED=$((FAILED + 1))
fi

# ============================================================================
# Test 2: VXLAN interfaces exist
# ============================================================================
echo -n "[2/10] Checking VXLAN interfaces exist... "
if ip netns exec ns-host1 ip link show vxlan100 > /dev/null 2>&1 && \
   ip netns exec ns-host2 ip link show vxlan100 > /dev/null 2>&1; then
    echo -e "${GREEN} PASS${NC}"
else
    echo -e "${RED} FAIL${NC}"
    FAILED=$((FAILED + 1))
fi

# ============================================================================
# Test 3: VXLAN connected to bridges
# ============================================================================
echo -n "[3/10] Checking VXLAN is connected to bridges... "
if ip netns exec ns-host1 bridge link show | grep -q vxlan100 && \
   ip netns exec ns-host2 bridge link show | grep -q vxlan100; then
    echo -e "${GREEN} PASS${NC}"
else
    echo -e "${RED} FAIL${NC}"
    FAILED=$((FAILED + 1))
fi

# ============================================================================
# Test 4: IP Forwarding enabled
# ============================================================================
echo -n "[4/10] Checking IP forwarding is enabled... "
FWD1=$(ip netns exec ns-host1 sysctl -n net.ipv4.ip_forward)
FWD2=$(ip netns exec ns-host2 sysctl -n net.ipv4.ip_forward)
if [ "$FWD1" = "1" ] && [ "$FWD2" = "1" ]; then
    echo -e "${GREEN} PASS${NC}"
else
    echo -e "${RED} FAIL (host1=$FWD1, host2=$FWD2)${NC}"
    FAILED=$((FAILED + 1))
fi

# ============================================================================
# Test 5: MTU is correct (1450)
# ============================================================================
echo -n "[5/10] Checking MTU is 1450 (VXLAN overhead)... "
MTU_A1=$(ip netns exec ns-pod-a1 ip link show veth-pod-a1 2>/dev/null | grep -oP 'mtu \K\d+' || echo "0")
MTU_B1=$(ip netns exec ns-pod-b1 ip link show veth-pod-b1 2>/dev/null | grep -oP 'mtu \K\d+' || echo "0")

if [ "$MTU_A1" = "1450" ] && [ "$MTU_B1" = "1450" ]; then
    echo -e "${GREEN} PASS${NC}"
else
    echo -e "${RED} FAIL (pod-a1=$MTU_A1, pod-b1=$MTU_B1, expected=1450)${NC}"
    FAILED=$((FAILED + 1))
fi

# ============================================================================
# Test 6: Local connectivity on host1
# ============================================================================
echo -n "[6/10] Testing local connectivity on host1 (pod-a1 → pod-a2)... "
if ip netns exec ns-pod-a1 ping -c 1 -W 1 10.10.0.12 > /dev/null 2>&1; then
    echo -e "${GREEN} PASS${NC}"
else
    echo -e "${RED} FAIL${NC}"
    FAILED=$((FAILED + 1))
fi

# ============================================================================
# Test 7: Local connectivity on host2
# ============================================================================
echo -n "[7/10] Testing local connectivity on host2 (pod-b1 → pod-b2)... "
if ip netns exec ns-pod-b1 ping -c 1 -W 1 10.10.0.22 > /dev/null 2>&1; then
    echo -e "${GREEN} PASS${NC}"
else
    echo -e "${RED} FAIL${NC}"
    FAILED=$((FAILED + 1))
fi

# ============================================================================
# Test 8: Cross-host overlay (host1 → host2)
# ============================================================================
echo -n "[8/10] Testing VXLAN overlay: pod-a1 → pod-b1 (cross-host)... "
if ip netns exec ns-pod-a1 ping -c 2 -W 2 10.10.0.21 > /dev/null 2>&1; then
    echo -e "${GREEN} PASS${NC}"
    
    # Check TTL
    TTL=$(ip netns exec ns-pod-a1 ping -c 1 10.10.0.21 2>/dev/null | grep "ttl=" | grep -oP "ttl=\K\d+" || echo "unknown")
    if [ "$TTL" = "64" ]; then
        echo "   ${GREEN}✓${NC} TTL=64 (correct - Layer 2 tunnel, no routing)"
    elif [ "$TTL" = "63" ]; then
        echo "   ${RED}⚠${NC}  TTL=63 (unexpected - should be 64 for L2 tunnel)"
    else
        echo "    TTL=$TTL"
    fi
else
    echo -e "${RED} FAIL${NC}"
    echo "   ${RED} ${NC} Try manually: sudo ip netns exec ns-pod-a1 ping -c 5 10.10.0.21"
    FAILED=$((FAILED + 1))
fi

# ============================================================================
# Test 9: Reverse direction (host2 → host1)
# ============================================================================
echo -n "[9/10] Testing reverse overlay: pod-b1 → pod-a1... "
if ip netns exec ns-pod-b1 ping -c 2 -W 2 10.10.0.11 > /dev/null 2>&1; then
    echo -e "${GREEN} PASS${NC}"
else
    echo -e "${RED} FAIL${NC}"
    FAILED=$((FAILED + 1))
fi

# ============================================================================
# Test 10: VXLAN encapsulation (UDP traffic)
# ============================================================================
echo -n "[10/10] Testing VXLAN encapsulation (UDP port 4789)... "

# Start tcpdump in background
timeout 3 ip netns exec ns-host1 tcpdump -i veth-h1 -n udp port 4789 -c 2 > /tmp/vxlan_capture.txt 2>&1 &
TCPDUMP_PID=$!

# Give tcpdump time to start
sleep 0.5

# Generate traffic
ip netns exec ns-pod-a1 ping -c 2 -W 1 10.10.0.21 > /dev/null 2>&1

# Wait for tcpdump
wait $TCPDUMP_PID 2>/dev/null

# Check if we captured VXLAN traffic
if grep -q "VXLAN" /tmp/vxlan_capture.txt 2>/dev/null && \
   grep -q "vni 100" /tmp/vxlan_capture.txt 2>/dev/null; then
    echo -e "${GREEN} PASS (VXLAN encapsulation working)${NC}"
else
    echo -e "${RED} FAIL (No VXLAN traffic detected)${NC}"
    FAILED=$((FAILED + 1))
fi

rm -f /tmp/vxlan_capture.txt

# ============================================================================
# Summary
# ============================================================================
echo ""
echo "═══════════════════════════════════════════════════════════"

if [ $FAILED -eq 0 ]; then
    echo -e "${GREEN} All tests passed! VXLAN overlay is working correctly.${NC}"
    echo ""
    echo -e "${BLUE} Configuration Summary:${NC}"
    echo ""
    echo "Underlay Network: 192.168.100.0/24"
    echo "Overlay Network:  10.10.0.0/24 (Layer 2 stretch)"
    echo "VNI:              100"
    echo "MTU:              1450 (1500 - 50 bytes VXLAN overhead)"
    echo "IP Forwarding:    Enabled on both hosts"
    echo ""
    echo -e "${BLUE} FDB (Forwarding Database):${NC}"
    echo "Host1:"
    ip netns exec ns-host1 bridge fdb show dev vxlan100 | head -3 | sed 's/^/  /'
    echo ""
    echo "Host2:"
    ip netns exec ns-host2 bridge fdb show dev vxlan100 | head -3 | sed 's/^/  /'
    exit 0
else
    echo -e "${RED} $FAILED test(s) failed${NC}"
    echo ""
    echo -e "${BLUE} Troubleshooting tips:${NC}"
    echo "   1. Check if all namespaces exist: ip netns list"
    echo "   2. Verify underlay connectivity: sudo ip netns exec ns-host1 ping 192.168.100.2"
    echo "   3. Check IP forwarding: sudo ip netns exec ns-host1 sysctl net.ipv4.ip_forward"
    echo "   4. Verify MTU: sudo ip netns exec ns-pod-a1 ip link show | grep mtu"
    echo "   5. Check VXLAN config: sudo ip netns exec ns-host1 ip -d link show vxlan100"
    echo "   6. See VXLAN traffic: sudo ip netns exec ns-host1 tcpdump -i veth-h1 -n udp port 4789"
    echo "   7. Try running setup.sh again: sudo ./setup.sh"
    exit 1
fi
