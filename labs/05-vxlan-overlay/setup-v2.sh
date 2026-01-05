#!/bin/bash
# ============================================================================
# Lab 05: VXLAN Overlay Networks (Versión Corregida y Optimizada)
# ============================================================================
set -e

# Colores para salida limpia
GREEN='\033[0;32m'
BLUE='\033[0;34m'
RED='\033[0;31m'
NC='\033[0m' # No Color

if [[ $EUID -ne 0 ]]; then
   echo -e "${RED}❌ Este script debe ejecutarse como root (use sudo)${NC}"
   exit 1
fi

echo -e "${BLUE} Iniciando Setup de Lab 05: VXLAN Overlay (L2 Stretch)${NC}"

# ============================================================================
# FUNCION DE LIMPIEZA (Idempotencia)
# ============================================================================
cleanup() {
    echo -e "${BLUE} Limpiando configuraciones previas...${NC}"
    ip link del br-underlay 2>/dev/null || true
    for ns in ns-host1 ns-host2 pod-a1 pod-a2 pod-b1 pod-b2; do
        ip netns del $ns 2>/dev/null || true
    done
}

cleanup

# ============================================================================
# PHASE 1: Underlay Network (Simulación de red física)
# ============================================================================
echo -e "\n${GREEN}═══════════════════════════════════════════════════════════"
echo "PHASE 1: Underlay Network (192.168.100.0/24)"
echo -e "═══════════════════════════════════════════════════════════${NC}"

# 1. Crear Namespaces de los Hosts
ip netns add ns-host1
ip netns add ns-host2

# 2. Crear Bridge Underlay (El "Switch Físico")
ip link add br-underlay type bridge
ip addr add 192.168.100.254/24 dev br-underlay
ip link set br-underlay up

# 3. Conectar Hosts al Bridge Underlay
for h in 1 2; do
    ip link add veth-h$h type veth peer name veth-h$h-br
    ip link set veth-h$h netns ns-host$h
    ip link set veth-h$h-br master br-underlay
    ip link set veth-h$h-br up
    
    ip netns exec ns-host$h ip addr add 192.168.100.$h/24 dev veth-h$h
    ip netns exec ns-host$h ip link set veth-h$h up
    ip netns exec ns-host$h ip link set lo up
    # Habilitar forwarding para que el host actúe como router/bridge VXLAN
    ip netns exec ns-host$h sysctl -w net.ipv4.ip_forward=1 > /dev/null
done

# ============================================================================
# PHASE 2: VXLAN Configuration (VNI 100)
# ============================================================================
echo -e "\n${GREEN}═══════════════════════════════════════════════════════════"
echo "PHASE 2: VXLAN Tunnels & Pod Bridges"
echo -e "═══════════════════════════════════════════════════════════${NC}"

# Configurar VXLAN y Bridges en cada Host
# Host 1
ip netns exec ns-host1 ip link add vxlan100 type vxlan id 100 dstport 4789 local 192.168.100.1 dev veth-h1 nolearning
ip netns exec ns-host1 ip link add br-pods type bridge
ip netns exec ns-host1 ip link set vxlan100 master br-pods
ip netns exec ns-host1 ip link set vxlan100 up
ip netns exec ns-host1 ip link set br-pods up

# Host 2
ip netns exec ns-host2 ip link add vxlan100 type vxlan id 100 dstport 4789 local 192.168.100.2 dev veth-h2 nolearning
ip netns exec ns-host2 ip link add br-pods type bridge
ip netns exec ns-host2 ip link set vxlan100 master br-pods
ip netns exec ns-host2 ip link set vxlan100 up
ip netns exec ns-host2 ip link set br-pods up

# FDB Entries (Inundación estática para evitar necesidad de Multicast en el lab)
ip netns exec ns-host1 bridge fdb append 00:00:00:00:00:00 dev vxlan100 dst 192.168.100.2
ip netns exec ns-host2 bridge fdb append 00:00:00:00:00:00 dev vxlan100 dst 192.168.100.1

# ============================================================================
# PHASE 3: Pods Creation (L2 Stretch Subnet: 10.10.0.0/24)
# ============================================================================
echo -e "\n${GREEN}═══════════════════════════════════════════════════════════"
echo "PHASE 3: Creating Pods (MTU 1450)"
echo -e "═══════════════════════════════════════════════════════════${NC}"

create_pod() {
    local pod_name=$1
    local host_ns=$2
    local pod_ip=$3
    
    ip netns add $pod_name
    
    # NOMBRES MÁS CORTOS (max 15 chars)
    local veth_pod="veth-$pod_name"
    local veth_br="vbr-$pod_name"  # Cambiado a nombre más corto
    
    ip link add $veth_pod type veth peer name $veth_br
    
    # El MTU de 1450 es vital para VXLAN (1500 - 50 bytes de cabecera)
    ip link set $veth_pod mtu 1450
    ip link set $veth_br mtu 1450
    
    ip link set $veth_pod netns $pod_name
    ip link set $veth_br netns $host_ns
    
    ip netns exec $host_ns ip link set $veth_br master br-pods
    ip netns exec $host_ns ip link set $veth_br up
    
    ip netns exec $pod_name ip addr add $pod_ip/24 dev $veth_pod
    ip netns exec $pod_name ip link set $veth_pod up
    ip netns exec $pod_name ip link set lo up
}

# Pods en Host 1
echo "[+] Creando Pods en Host 1..."
create_pod "pod-a1" "ns-host1" "10.10.0.11"
create_pod "pod-a2" "ns-host1" "10.10.0.12"

# Pods en Host 2
echo "[+] Creando Pods en Host 2..."
create_pod "pod-b1" "ns-host2" "10.10.0.21"
create_pod "pod-b2" "ns-host2" "10.10.0.22"

# ============================================================================
# VERIFICATION
# ============================================================================
echo -e "\n${GREEN}═══════════════════════════════════════════════════════════"
echo "VERIFICATION"
echo -e "═══════════════════════════════════════════════════════════${NC}"

sleep 2  # Dar tiempo a que interfaces estabilicen

# Test 1: Conectividad Local
echo -n "1. Local (Pod A1 -> Pod A2): "
if ip netns exec pod-a1 ping -c 1 -W 1 10.10.0.12 > /dev/null 2>&1; then
    echo -e "${GREEN}PASS${NC}"
else
    echo -e "${RED}FAIL${NC}"
fi

# Test 2: Conectividad VXLAN (Cruzar el túnel)
echo -n "2. VXLAN Overlay (Pod A1 -> Pod B1): "
# Un poco más de tiempo el primer ping para el aprendizaje ARP
if ip netns exec pod-a1 ping -c 2 -W 2 10.10.0.21 > /dev/null 2>&1; then
    echo -e "${GREEN}PASS!${NC}"
else
    echo -e "${RED}FAIL (puede necesitar ARP)${NC}"
fi

# Test 3: Ver ARP table cross-host
echo -e "\n${BLUE} ARP Table en Pod A1:${NC}"
ip netns exec pod-a1 ip neigh show

echo -e "\n${BLUE} MAC Table en Bridge Host1:${NC}"
ip netns exec ns-host1 bridge fdb show br br-pods

echo -e "\n${BLUE} Lab configurado con éxito.${NC}"
echo -e "Pruebe manualmente: ${GREEN}sudo ip netns exec pod-a1 ping 10.10.0.21${NC}"
echo -e "Ver encapsulación:  ${GREEN}sudo ip netns exec ns-host1 tcpdump -i veth-h1 -n udp port 4789${NC}"

# ============================================================================
# DEBUG INFO
# ============================================================================
echo -e "\n${BLUE}═══════════════════════════════════════════════════════════"
echo "DEBUG INFO"
echo -e "═══════════════════════════════════════════════════════════${NC}"

echo -e "${GREEN} Namespaces creados:${NC}"
ip netns list

echo -e "\n${GREEN} Interfaces en cada host:${NC}"
for ns in ns-host1 ns-host2; do
    echo -e "\nHost $ns:"
    ip netns exec $ns ip link show | grep -E "(veth|vxlan|br-pods)" | awk '{print "  " $2}'
done

echo -e "\n${GREEN} IPs asignadas:${NC}"
echo "Underlay:"
echo "  Host1: 192.168.100.1"
echo "  Host2: 192.168.100.2"
echo "Overlay (pods):"
echo "  pod-a1: 10.10.0.11"
echo "  pod-a2: 10.10.0.12"
echo "  pod-b1: 10.10.0.21"
echo "  pod-b2: 10.10.0.22"
```

