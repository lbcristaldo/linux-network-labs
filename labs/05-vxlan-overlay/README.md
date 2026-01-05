# Lab 05: VXLAN Overlay Networks

## Objetivo

Entender cómo funcionan las **redes overlay** usando VXLAN (Virtual Extensible LAN). Vamos a conectar dos "hosts" diferentes (simulados con namespaces) para que sus redes internas puedan comunicarse como si estuvieran en la **misma LAN física**, aunque estén en máquinas completamente separadas.

Este es **exactamente** el mecanismo que usan:
- Kubernetes CNI plugins (Flannel, Calico)
- Docker Swarm para networking multi-host
- Cloud providers para VPCs (Virtual Private Clouds)

**Diferencia clave con los labs anteriores:**

- **Lab 03 (Router):** Conectamos subnets diferentes usando routing (Layer 3)
- **Lab 05 (VXLAN):** Extendemos una **misma LAN** sobre múltiples hosts (Layer 2)

## Topología
```mermaid
graph TB
    subgraph "Host 1 (ns-host1)"
        H1[veth-h1: 192.168.100.1]
        
        subgraph "Red Overlay: 10.10.0.0/24"
            P1A[Pod A1<br/>10.10.0.11]
            P1B[Pod A2<br/>10.10.0.12]
        end
        
        BR1[br-pods<br/>sin IP]
        VXLAN1[vxlan100<br/>VNI: 100]
        
        P1A --> BR1
        P1B --> BR1
        BR1 --> VXLAN1
        VXLAN1 --> H1
    end
    
    subgraph "Host 2 (ns-host2)"
        H2[veth-h2: 192.168.100.2]
        
        subgraph "Red Overlay: 10.10.0.0/24"
            P2A[Pod B1<br/>10.10.0.21]
            P2B[Pod B2<br/>10.10.0.22]
        end
        
        BR2[br-pods<br/>sin IP]
        VXLAN2[vxlan100<br/>VNI: 100]
        
        P2A --> BR2
        P2B --> BR2
        BR2 --> VXLAN2
        VXLAN2 --> H2
    end
    
    H1 <==>|"Underlay Network<br/>192.168.100.0/24<br/>(UDP 4789)"| H2
    
    P1A -.->|"MISMA LAN (10.10.0.0/24)<br/>via VXLAN"| P2A
    P1B -.->|"MISMA LAN"| P2B
    
    style P1A fill:#ffcccc
    style P1B fill:#ffcccc
    style P2A fill:#ccffcc
    style P2B fill:#ccffcc
    style VXLAN1 fill:#ffffcc
    style VXLAN2 fill:#ffffcc
```

**Punto clave:** Todos los pods están en la **misma subnet** (10.10.0.0/24). VXLAN "estira" esta LAN sobre los dos hosts.

## Conceptos Clave

### ¿Qué es VXLAN?

**VXLAN (Virtual Extensible LAN)** es un protocolo que encapsula frames Ethernet dentro de paquetes UDP. Esto permite crear redes virtuales (overlays) sobre una red física existente (underlay).

**Analogía:** Es como enviar una carta (frame Ethernet) dentro de un sobre más grande (paquete UDP). El sobre exterior viaja por la red física, pero la carta interior mantiene sus direcciones originales.

### Diferencia Crítica: Layer 2 vs Layer 3

| Lab 03 (Router) | Lab 05 (VXLAN) |
|-----------------|----------------|
| Subnets **diferentes** (10.0.1.0/24, 10.0.3.0/24) | **Misma subnet** (10.10.0.0/24) |
| Layer 3 - Routing entre redes | Layer 2 - Extender una LAN |
| TTL se decrementa (63) | TTL NO se decrementa (64) |
| Necesita rutas explícitas | El bridge maneja todo |
| Hosts actúan como routers | Hosts actúan como switches |

**VXLAN está diseñado para extender una LAN, no para routear entre subnets diferentes.**

### Componentes de VXLAN
```mermaid
sequenceDiagram
    participant PodA as Pod A1<br/>10.10.0.11
    participant VXLAN1 as VXLAN (Host1)<br/>VNI: 100
    participant Net as Red Física<br/>UDP
    participant VXLAN2 as VXLAN (Host2)<br/>VNI: 100
    participant PodB as Pod B1<br/>10.10.0.21
    
    Note over PodA,PodB: Pod A1 quiere hacer ping a Pod B1 (misma subnet)
    
    PodA->>VXLAN1: Frame Ethernet<br/>src_mac=aa:bb:cc dst_mac=dd:ee:ff<br/>src_ip=10.10.0.11 dst_ip=10.10.0.21
    
    Note over VXLAN1: Encapsular en UDP
    
    VXLAN1->>Net: Paquete UDP<br/>src=192.168.100.1:random<br/>dst=192.168.100.2:4789<br/>payload=[VXLAN header + Frame original]
    
    Net->>VXLAN2: (el paquete UDP viaja por la red)
    
    Note over VXLAN2: Desencapsular
    
    VXLAN2->>PodB: Frame Ethernet original<br/>src_mac=aa:bb:cc dst_mac=dd:ee:ff<br/>src_ip=10.10.0.11 dst_ip=10.10.0.21
    
    Note over PodA,PodB: Para Pod B1, parece que Pod A1 está<br/>en el mismo switch
```

**Elementos clave:**

1. **VNI (VXLAN Network Identifier):** Un número de 24 bits (100 en este lab) que identifica la red virtual.

2. **VTEP (VXLAN Tunnel Endpoint):** El punto donde se encapsula/desencapsula el tráfico. En nuestro lab, `vxlan100` es el VTEP.

3. **Underlay Network:** La red física (192.168.100.0/24) que transporta los paquetes UDP encapsulados.

4. **Overlay Network:** La red virtual (10.10.0.0/24) que los pods ven como una LAN local.

5. **Puerto UDP 4789:** El puerto estándar donde escuchan los VTEPs.

### Overhead y MTU

**VXLAN agrega 50 bytes de overhead:**
```
Overhead breakdown:
- Outer Ethernet header: 14 bytes
- Outer IP header: 20 bytes
- Outer UDP header: 8 bytes
- VXLAN header: 8 bytes
─────────────────────────────
Total: 50 bytes
```

**Por eso el MTU de los pods es 1450:**
- Underlay MTU: 1500 (estándar)
- VXLAN overhead: 50
- Payload máximo: 1450

Si un pod intenta enviar un paquete de 1500 bytes, al encapsularse serían 1550 bytes → excede el MTU del underlay → fragmentación o descarte.

## Instalación Rápida
```bash
cd labs/05-vxlan-overlay
sudo ./setup.sh

# Verificar conectividad overlay
sudo ip netns exec ns-pod-a1 ping -c 3 10.10.0.21  # Pod A1 → Pod B1
sudo ip netns exec ns-pod-b1 ping -c 3 10.10.0.11  # Pod B1 → Pod A1
```

**Deberías ver `ttl=64`** - a diferencia del Lab 03 donde era 63. Aquí el TTL NO se decrementa porque no hay routing, es un túnel Layer 2.

## Arquitectura del Lab (Detallada)

### Red Underlay (Física)
```
Root Namespace:
  └─ br-underlay (192.168.100.254/24)
       ├─ veth-h1-root → conecta a ns-host1
       └─ veth-h2-root → conecta a ns-host2

ns-host1:
  └─ veth-h1 (192.168.100.1/24)
  
ns-host2:
  └─ veth-h2 (192.168.100.2/24)
```

Esta es la "red física" que transporta los paquetes VXLAN encapsulados.

### Red Overlay (Virtual)
```
ns-host1:
  ├─ br-pods (sin IP, solo switching)
  │   ├─ vxlan100 (túnel al otro host)
  │   ├─ veth-pod-a1-br → ns-pod-a1
  │   └─ veth-pod-a2-br → ns-pod-a2
  └─ sysctl net.ipv4.ip_forward=1

ns-host2:
  ├─ br-pods (sin IP, solo switching)
  │   ├─ vxlan100 (túnel al otro host)
  │   ├─ veth-pod-b1-br → ns-pod-b1
  │   └─ veth-pod-b2-br → ns-pod-b2
  └─ sysctl net.ipv4.ip_forward=1

Pods (todos en 10.10.0.0/24):
  ├─ ns-pod-a1: 10.10.0.11/24
  ├─ ns-pod-a2: 10.10.0.12/24
  ├─ ns-pod-b1: 10.10.0.21/24
  └─ ns-pod-b2: 10.10.0.22/24
```

### IP Forwarding

Aunque parezca contradictorio (VXLAN es Layer 2), necesitamos `ip_forward=1` en los hosts porque:

- Los paquetes entran por `veth-hX` (underlay)
- Se desencapsulan en `vxlan100`
- Se forwardean al bridge `br-pods`
- Salen por los veth de los pods

Este forwarding entre interfaces (veth-hX → vxlan100 → br-pods) requiere que el kernel tenga IP forwarding habilitado.

## Verificación: El Momento de la Verdad
```bash
# Desde Pod A1 hacer ping a Pod B1 (cross-host)
sudo ip netns exec ns-pod-a1 ping -c 4 10.10.0.21
```

**Output esperado:**
```
PING 10.10.0.21 (10.10.0.21) 56(84) bytes of data.
64 bytes from 10.10.0.21: icmp_seq=1 ttl=64 time=0.234 ms
64 bytes from 10.10.0.21: icmp_seq=2 ttl=64 time=0.187 ms
64 bytes from 10.10.0.21: icmp_seq=3 ttl=64 time=0.192 ms
64 bytes from 10.10.0.21: icmp_seq=4 ttl=64 time=0.201 ms
```

**¡Funcionó!** 

**Observaciones:**

1. **TTL=64**: No se decrementó (vs TTL=63 en Lab 03 con routing). VXLAN es un túnel Layer 2.

2. **Latencia ~0.2ms**: Ligeramente más alta que en labs anteriores (~0.07ms) por el overhead del encapsulamiento VXLAN.

3. **Misma subnet**: Todos los pods están en 10.10.0.0/24, como si estuvieran conectados al mismo switch.

## Experimentos de Debugging

### Experimento 1: Ver el Encapsulamiento VXLAN en Acción

Vamos a capturar tráfico en tres lugares simultáneamente para ver cómo el paquete se transforma.

Abrí **3 terminales**:

**Terminal 1 - Capturar en el pod (antes del encapsulamiento):**
```bash
sudo ip netns exec ns-pod-a1 tcpdump -i veth-pod-a1 -n icmp
```

**Terminal 2 - Capturar en el underlay (el paquete UDP encapsulado):**
```bash
sudo ip netns exec ns-host1 tcpdump -i veth-h1 -n -v udp port 4789
```

**Terminal 3 - Hacer ping:**
```bash
sudo ip netns exec ns-pod-a1 ping -c 2 10.10.0.21
```

**Terminal 1 (dentro del pod):**
```
ICMP echo request, 10.10.0.11 > 10.10.0.21
```
Paquete ICMP normal.

**Terminal 2 (red underlay):**
```
192.168.100.1.XXXXX > 192.168.100.2.4789: VXLAN, flags [I] (0x08), vni 100
    10.10.0.11 > 10.10.0.21: ICMP echo request
```

**¡Aquí se ve la magia!** El paquete ICMP está **dentro** de un paquete UDP que viaja entre las IPs del underlay.

**Estructura del paquete en el underlay:**
```
┌────────────────────────────────────────────┐
│ Outer Ethernet Header                      │
├────────────────────────────────────────────┤
│ Outer IP Header                            │
│  src: 192.168.100.1                        │
│  dst: 192.168.100.2                        │
├────────────────────────────────────────────┤
│ Outer UDP Header                           │
│  src_port: random                          │
│  dst_port: 4789                            │
├────────────────────────────────────────────┤
│ VXLAN Header (8 bytes)                     │
│  VNI: 100                                  │
├────────────────────────────────────────────┤
│ ┌────────────────────────────────────────┐ │
│ │ Inner Ethernet Frame                   │ │
│ ├────────────────────────────────────────┤ │
│ │ Inner IP Header                        │ │
│ │  src: 10.10.0.11                       │ │
│ │  dst: 10.10.0.21                       │ │
│ ├────────────────────────────────────────┤ │
│ │ ICMP Echo Request                      │ │
│ └────────────────────────────────────────┘ │
└────────────────────────────────────────────┘
```

### Experimento 2: Ver la Tabla FDB del VXLAN

VXLAN mantiene una Forwarding Database (FDB) que indica dónde enviar el tráfico.
```bash
# Ver la FDB del VXLAN en host1
sudo ip netns exec ns-host1 bridge fdb show dev vxlan100
```

**Output:**
```
00:00:00:00:00:00 dst 192.168.100.2 self permanent
<MAC-de-pod-b1> dst 192.168.100.2 self
<MAC-de-pod-b2> dst 192.168.100.2 self
```

**Interpretación:**
- **Primera entrada (`00:00:00:00:00:00`):** Default - todo lo desconocido va a 192.168.100.2
- **Siguientes entradas:** MACs específicas que el VXLAN aprendió están en host2

**¿Cómo aprendió estas MACs?**

1. Pod A1 hace ARP request: "¿Quién tiene 10.10.0.21?"
2. El ARP se encapsula en VXLAN y se envía a 192.168.100.2 (por la entrada default)
3. Host2 desencapsula y forwardea al bridge
4. Pod B1 responde con ARP reply
5. Host1 recibe la respuesta y aprende: "La MAC de Pod B1 está detrás de 192.168.100.2"
6. Lo guarda en la FDB

### Experimento 3: Verificar el MTU
```bash
# Ver MTU de las interfaces de los pods
sudo ip netns exec ns-pod-a1 ip link show veth-pod-a1 | grep mtu
```

**Deberías ver:**
```
mtu 1450
```

**Probar con diferentes tamaños de paquete:**
```bash
# Paquete pequeño (funciona)
sudo ip netns exec ns-pod-a1 ping -c 1 -s 64 10.10.0.21

# Paquete en el límite (funciona)
sudo ip netns exec ns-pod-a1 ping -c 1 -s 1422 10.10.0.21

# Paquete demasiado grande (falla)
sudo ip netns exec ns-pod-a1 ping -c 1 -s 1500 10.10.0.21
# Error: ping: local error: message too long, mtu=1450
```

### Experimento 4: Romper y Arreglar el Túnel
```bash
# Romper: bajar el VXLAN en host1
sudo ip netns exec ns-host1 ip link set vxlan100 down

# Intentar ping (debería fallar)
sudo ip netns exec ns-pod-a1 ping -c 2 10.10.0.21

# Arreglar: levantar el VXLAN
sudo ip netns exec ns-host1 ip link set vxlan100 up

# Ping funciona de nuevo
sudo ip netns exec ns-pod-a1 ping -c 2 10.10.0.21
```

### Experimento 5: Ver IP Forwarding en Acción
```bash
# Ver el estado de IP forwarding
sudo ip netns exec ns-host1 sysctl net.ipv4.ip_forward
# Debe ser: net.ipv4.ip_forward = 1

# Deshabilitarlo (rompe el túnel)
sudo ip netns exec ns-host1 sysctl -w net.ipv4.ip_forward=0

# Intentar ping
sudo ip netns exec ns-pod-a1 ping -c 2 10.10.0.21
# Falla - no hay forwarding entre interfaces

# Restaurar
sudo ip netns exec ns-host1 sysctl -w net.ipv4.ip_forward=1
```

## Preguntas de Comprensión

### 1. ¿Por qué todos los pods están en la misma subnet (10.10.0.0/24)?

<details>
<summary>Ver respuesta</summary>

**VXLAN es un protocolo de Layer 2** diseñado para **extender una LAN** sobre múltiples ubicaciones físicas.

Si usáramos subnets diferentes (como 10.10.1.0/24 y 10.10.2.0/24), necesitaríamos:
- Routing explícito (Layer 3)
- Los pods necesitarían default gateways
- El bridge no podría forwardear directamente
- Estaríamos usando VXLAN de forma incorrecta

**Con la misma subnet:**
- El bridge puede forwardear frames directamente
- No necesitamos routing
- Los pods se ven como si estuvieran en el mismo switch
- Es el uso correcto de VXLAN

**Analogía:** VXLAN es como un cable Ethernet muy largo que conecta dos switches. No conecta dos routers.

</details>

### 2. ¿Por qué necesitamos `ip_forward=1` si VXLAN es Layer 2?

<details>
<summary>Ver respuesta</summary>

Aunque el overlay es Layer 2, el **proceso de encapsulamiento/desencapsulamiento** requiere que el kernel forwardee paquetes entre interfaces:

**Flujo del paquete:**
```
Pod A1 → veth-pod-a1-br → br-pods → vxlan100 → veth-h1 → underlay
```

Cada `→` es un "salto" entre interfaces. Sin `ip_forward=1`, el kernel descartaría el paquete al intentar pasar de una interfaz a otra.

**Específicamente:**
- Paquete llega a `br-pods` desde un pod
- Bridge decide enviarlo por `vxlan100`
- **Aquí el kernel necesita forwardear** del bridge al vxlan
- Sin ip_forward, el paquete se descarta

Es un detalle de implementación del kernel de Linux - el forwarding entre interfaces requiere esta flag habilitada.

</details>

### 3. ¿Por qué el MTU es 1450 y no 1500?

<details>
<summary>Ver respuesta</summary>

**VXLAN agrega 50 bytes de overhead:**
- Outer Ethernet: 14 bytes
- Outer IP: 20 bytes
- Outer UDP: 8 bytes
- VXLAN header: 8 bytes
- **Total: 50 bytes**

**Sin ajustar el MTU:**
```
Pod envía paquete de 1500 bytes
  ↓
VXLAN encapsula: 1500 + 50 = 1550 bytes
  ↓
Underlay tiene MTU 1500
  ↓
Paquete no cabe → fragmentación o descarte
```

**Con MTU 1450:**
```
Pod envía paquete de máximo 1450 bytes
  ↓
VXLAN encapsula: 1450 + 50 = 1500 bytes
  ↓
Cabe perfectamente en el underlay (MTU 1500)
```

**En producción:** Los cloud providers suelen usar MTU 9000 (jumbo frames) en el underlay para evitar este problema.

</details>

### 4. ¿Cuál es la diferencia entre el bridge `br-pods` y el bridge `docker0`?

<details>
<summary>Ver respuesta</summary>

**Conceptualmente son idénticos** - ambos son bridges Linux que conectan contenedores/pods.

**Diferencias en la práctica:**

| br-pods (nuestro lab) | docker0 (Docker) |
|-----------------------|------------------|
| No tiene IP asignada | Tiene IP (ej: 172.17.0.1) |
| VXLAN conectado como puerto | Sin VXLAN (solo local) |
| Pods en misma subnet cross-host | Contenedores solo en el mismo host |
| Para networking multi-host | Para networking local |

**Docker con overlay network** (swarm mode) hace algo muy similar a nuestro lab:
- Crea un bridge
- Conecta un VXLAN
- Todos los contenedores en la misma subnet

La diferencia es que Docker lo hace automáticamente, nosotros lo hicimos manualmente para entender el mecanismo.

</details>

### 5. ¿Qué pasa si hay más de 2 hosts?

<details>
<summary>Ver respuesta</summary>

Con nuestra configuración actual (FDB estática con `00:00:00:00:00:00`), agregar un tercer host es problemático:

**Problema:**
```
Host1 tiene FDB: 00:00:00:00:00:00 → 192.168.100.2 (host2)
```

Si agregamos host3 (192.168.100.3), host1 seguiría enviando TODO a host2, incluso el tráfico destinado a host3.

**Soluciones:**

1. **Multicast (más común en labs):**
```bash
   ip link add vxlan100 type vxlan id 100 group 239.1.1.1 ...
```
   Todos los hosts se unen a un grupo multicast. El aprendizaje de MACs es automático.

2. **BGP EVPN (producción):**
   - Los hosts anuncian sus MACs via BGP
   - Un control plane distribuye esta información
   - Cada host sabe exactamente dónde está cada MAC
   - Esto es lo que usan Calico, Cilium en Kubernetes

3. **FDB estáticas para cada par:**
```bash
   # En host1
   bridge fdb append <MAC-pod-host2> dev vxlan100 dst 192.168.100.2
   bridge fdb append <MAC-pod-host3> dev vxlan100 dst 192.168.100.3
```
   Funciona pero no escala.

**En Kubernetes:** Flannel/Calico manejan esto automáticamente con un control plane que distribuye la información de routing/MACs.

</details>

## Comparación con Labs Anteriores

| Lab | Conecta | Mecanismo | Layer | TTL | Subnet | Uso Real |
|-----|---------|-----------|-------|-----|--------|----------|
| **Lab 01** | 2 namespaces | veth pair directo | L2 | 64 | Misma | Pods en mismo nodo |
| **Lab 02** | 3 namespaces | Bridge (switch) | L2 | 64 | Misma | Pods en mismo nodo |
| **Lab 03** | 2 subnets | Router + IP forward | L3 | 63 | Diferentes | Gateway, NAT |
| **Lab 05** | 2 "hosts" | VXLAN overlay | L2 over L3 | 64 | **Misma** | Pods en nodos diferentes |

**Progresión:**
```
Lab 01-02: Networking local (mismo host, Layer 2)
Lab 03: Routing entre subnets (Layer 3)
Lab 05: Overlay networking (Layer 2 extendido sobre Layer 3)
```

## Aplicaciones Reales

### 1. Kubernetes con Flannel (VXLAN Backend)
```yaml
# ConfigMap de Flannel
{
  "Network": "10.244.0.0/16",
  "Backend": {
    "Type": "vxlan",
    "VNI": 1,
    "Port": 8472
  }
}
```

Cada nodo de Kubernetes:
- Obtiene una subnet de pods (ej: 10.244.1.0/24, 10.244.2.0/24)
- **Pero todos los pods están en el rango 10.244.0.0/16**
- Flannel crea túneles VXLAN entre todos los nodos
- Los pods pueden comunicarse como si estuvieran en la misma LAN

**Exactamente lo que hicimos en este lab**, pero a escala de cluster.

### 2. Docker Swarm Overlay Networks
```bash
docker network create --driver overlay my-network
```

Docker Swarm usa VXLAN internamente:
- Todos los contenedores en `my-network` están en la misma subnet
- VXLAN conecta los nodos
- Los contenedores se ven entre sí sin importar en qué nodo físico estén

### 3. Cloud Providers (AWS VPC, Azure VNET)
```
Tu VPC: 10.0.0.0/16
├── Subnet A (AZ-1): 10.0.1.0/24
├── Subnet B (AZ-2): 10.0.2.0/24
└── [VXLAN o similar conecta los AZs internamente]
```

Tus instancias EC2 en diferentes Availability Zones pueden estar en la misma subnet lógica gracias a tecnologías overlay como VXLAN (AWS no revela exactamente qué usan, pero es similar).

## Troubleshooting Común

### "Network is unreachable"

**Causa:** Probablemente deshabilitaste IP forwarding o la interfaz VXLAN está DOWN.
```bash
# Verificar IP forwarding
sudo ip netns exec ns-host1 sysctl net.ipv4.ip_forward
# Debe ser 1

# Verificar estado del VXLAN
sudo ip netns exec ns-host1 ip link show vxlan100 | grep UP
# Debe decir UP,LOWER_UP
```

### Ping funciona pero es lento (>100ms)

**Causa:** Posiblemente problemas de MTU causando fragmentación.
```bash
# Verificar MTU de los pods
sudo ip netns exec ns-pod-a1 ip link show | grep mtu
# Debe ser 1450

# Si es 1500, ajustarlo
sudo ip netns exec ns-pod-a1 ip link set veth-pod-a1 mtu 1450
```

### "Destination Host Unreachable"

**Causa:** El underlay no funciona o el VXLAN no está encapsulando.
```bash
# Test underlay
sudo ip netns exec ns-host1 ping 192.168.100.2

# Ver si hay tráfico UDP
sudo ip netns exec ns-host1 tcpdump -i veth-h1 -n udp port 4789
# Debería verse tráfico cuando hagas ping entre pods
```

### Los pods en el mismo host se comunican pero no cross-host

**Causa:** FDB no está configurada o el VXLAN no está en el bridge.
```bash
# Verificar FDB
sudo ip netns exec ns-host1 bridge fdb show dev vxlan100
# Debe tener: 00:00:00:00:00:00 dst 192.168.100.2

# Verificar que vxlan está en bridge
sudo ip netns exec ns-host1 bridge link show | grep vxlan100
# Debe aparecer con "master br-pods"
```

## Limpieza
```bash
sudo ./cleanup.sh
```

El script borra:
1. Todos los namespaces (pods y hosts)
2. El bridge underlay
3. Los veth pairs se borran automáticamente al borrar namespaces

