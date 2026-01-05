# Lab 03: Router with IP Forwarding

## Objetivo

Entender cómo funciona un **router real** a nivel del kernel de Linux. Vamos a conectar dos subnets completamente diferentes usando un namespace que actúa como router, habilitando **IP forwarding** para que los paquetes puedan viajar entre redes.

Este es exactamente el mecanismo que usan los routers hogareños, los cloud gateways, y los nodos de Kubernetes para routear tráfico entre pods en diferentes subnets.

## Topología
```mermaid
graph LR
    subgraph "Subnet A: 10.0.1.0/24"
        Red[ns-red<br/>10.0.1.2/24<br/>gateway: 10.0.1.1]
    end
    
    subgraph "ns-router"
        R1[veth-red-router<br/>10.0.1.1/24]
        R2[veth-green-rt<br/>10.0.3.1/24]
        R1 ---|IP Forward| R2
    end
    
    subgraph "Subnet B: 10.0.3.0/24"
        Green[ns-green<br/>10.0.3.2/24<br/>gateway: 10.0.3.1]
    end
    
    Red <-->|veth pair| R1
    R2 <-->|veth pair| Green
    
    style Red fill:#ffcccc
    style Green fill:#ccffcc
    style R1 fill:#ffffcc
    style R2 fill:#ffffcc
```

**Punto clave**: ns-red y ns-green están en **subnets diferentes** (10.0.1.0/24 vs 10.0.3.0/24). No pueden comunicarse directamente - necesitan un router en el medio.

## Conceptos Clave

### Router vs Bridge

En el lab anterior usamos un **bridge** (Layer 2). Ahora usamos un **router** (Layer 3):

| Característica | Bridge (Lab 02) | Router (Lab 03) |
|---------------|-----------------|-----------------|
| **Capa OSI** | Layer 2 (Data Link) | Layer 3 (Network) |
| **Trabaja con** | Direcciones MAC | Direcciones IP |
| **Subnets** | Todos en la misma subnet | Conecta subnets diferentes |
| **Forwarding** | Basado en MAC learning | Basado en routing tables |
| **TTL** | No modifica | Decrementa en cada hop |
| **Configuración hosts** | Opcional (DHCP puede dar gateway) | Requiere default gateway |
| **Aislamiento** | Mismo broadcast domain | Broadcast domains separados |

### IP Forwarding (`net.ipv4.ip_forward`)

Por defecto, cuando el kernel de Linux recibe un paquete IP destinado a otra dirección (no a sí mismo), **lo descarta**. Esto es por seguridad - no querés que cualquier máquina se convierta en router accidentalmente.

Para que un host pueda actuar como router, necesitás habilitar IP forwarding:
```bash
sysctl -w net.ipv4.ip_forward=1
```

**¿Qué hace esto?**
```mermaid
sequenceDiagram
    participant Red as ns-red<br/>(10.0.1.2)
    participant Router as ns-router<br/>(10.0.1.1 & 10.0.3.1)
    participant Green as ns-green<br/>(10.0.3.2)
    
    Note over Red: Quiero enviar a 10.0.3.2
    Red->>Router: Paquete dst=10.0.3.2<br/>src=10.0.1.2<br/>TTL=64
    
    alt ip_forward=0 (disabled)
        Router->>Router: Paquete no es para mí<br/>❌ DROP
        Note over Red: Timeout...
    else ip_forward=1 (enabled)
        Router->>Router: Consultar routing table<br/>10.0.3.0/24 dev veth-green-rt
        Note over Router: Decrementar TTL: 64→63
        Router->>Green: Forward paquete<br/>dst=10.0.3.2 src=10.0.1.2<br/>TTL=63
        Green->>Router: Reply dst=10.0.1.2<br/>src=10.0.3.2 TTL=64
        Router->>Router: Decrementar TTL: 64→63
        Router->>Red: Forward reply<br/>TTL=63
    end
```

### Default Gateway

Los hosts (ns-red y ns-green) necesitan saber: "¿A dónde envío paquetes que no están en mi subnet local?"

La respuesta es el **default gateway**:
```bash
ip route add default via 10.0.1.1
```

Esto le dice al kernel: "Para cualquier destino que no tenga una ruta específica, envíalo a 10.0.1.1 (el router)".

**Sin default gateway:**
```
ns-red intenta enviar a 10.0.3.2
  ↓
Consulta routing table: ¿Cómo llego a 10.0.3.0/24?
  ↓
No hay ruta 
  ↓
Error: "Network is unreachable"
```

**Con default gateway:**
```
ns-red intenta enviar a 10.0.3.2
  ↓
Consulta routing table: ¿Cómo llego a 10.0.3.0/24?
  ↓
No hay ruta específica, usar default gateway (10.0.1.1)
  ↓
Envía paquete al router 
```

### TTL (Time To Live)

Cada paquete IP tiene un campo TTL que indica cuántos "saltos" (routers) puede atravesar antes de ser descartado.

**¿Por qué existe?**
- Previene loops infinitos en la red
- Si hay un routing loop, el paquete no circula eternamente

**¿Qué hace un router con el TTL?**

1. Recibe paquete con TTL=64
2. Decrementa: TTL=63
3. Si TTL > 0: forwardea el paquete
4. Si TTL = 0: descarta y envía ICMP "Time Exceeded"

En nuestro lab:
```
ns-red envía con TTL=64
  ↓
ns-router recibe, decrementa a TTL=63, forwardea
  ↓
ns-green recibe con TTL=63 
```

**Esto prueba que el paquete pasó por un router.**

## Instalación Rápida
```bash
cd labs/03-router-lab
sudo ./setup.sh

# Verificar conectividad entre subnets
sudo ip netns exec ns-red ping -c 4 10.0.3.2
```

Si ves `ttl=63` en la respuesta, el routing está funcionando correctamente.

## Paso a Paso Manual

### 1. Crear los Namespaces
```bash
sudo ip netns add ns-red
sudo ip netns add ns-green
sudo ip netns add ns-router

# Habilitar loopback
sudo ip netns exec ns-red ip link set lo up
sudo ip netns exec ns-green ip link set lo up
sudo ip netns exec ns-router ip link set lo up
```

### 2. Conectar ns-red al Router (Subnet 10.0.1.0/24)
```bash
# Crear veth pair
sudo ip link add veth-red type veth peer name veth-red-router

# Mover cada extremo a su namespace
sudo ip link set veth-red netns ns-red
sudo ip link set veth-red-router netns ns-router

# Asignar IPs
sudo ip netns exec ns-red ip addr add 10.0.1.2/24 dev veth-red
sudo ip netns exec ns-router ip addr add 10.0.1.1/24 dev veth-red-router

# Levantar interfaces
sudo ip netns exec ns-red ip link set veth-red up
sudo ip netns exec ns-router ip link set veth-red-router up
```

**Verificar conectividad local (misma subnet):**
```bash
sudo ip netns exec ns-red ping -c 2 10.0.1.1
```

Esto debería funcionar porque están en la misma subnet (directamente conectados).

### 3. Conectar ns-green al Router (Subnet 10.0.3.0/24)

**Nota importante**: Usamos una subnet **diferente** (10.0.3.0/24 en vez de 10.0.1.0/24).
```bash
# Crear veth pair
sudo ip link add veth-green type veth peer name veth-green-rt

# Mover a namespaces
sudo ip link set veth-green netns ns-green
sudo ip link set veth-green-rt netns ns-router

# Asignar IPs (subnet DIFERENTE)
sudo ip netns exec ns-green ip addr add 10.0.3.2/24 dev veth-green
sudo ip netns exec ns-router ip addr add 10.0.3.1/24 dev veth-green-rt

# Levantar interfaces
sudo ip netns exec ns-green ip link set veth-green up
sudo ip netns exec ns-router ip link set veth-green-rt up
```

**Verificar conectividad local:**
```bash
sudo ip netns exec ns-green ping -c 2 10.0.3.1
```

### 4. Verificar Estado del Router

En este punto, el router tiene **dos interfaces en dos subnets diferentes**:
```bash
sudo ip netns exec ns-router ip addr show
```

**Deberías ver:**
```
1: lo: <LOOPBACK,UP,LOWER_UP> ...
    inet 127.0.0.1/8 scope host lo

10: veth-red-router@if9: <BROADCAST,MULTICAST,UP,LOWER_UP> ...
    inet 10.0.1.1/24 scope global veth-red-router

12: veth-green-rt@if11: <BROADCAST,MULTICAST,UP,LOWER_UP> ...
    inet 10.0.3.1/24 scope global veth-green-rt
```

El router es **multihomed** (tiene múltiples IPs en diferentes redes).

### 5. Intentar Ping Entre Subnets (Va a Fallar)
```bash
sudo ip netns exec ns-red ping -c 2 10.0.3.2
```

**Error esperado:**
```
ping: connect: Network is unreachable
```

**¿Por qué falla?**

Mirá la routing table de ns-red:
```bash
sudo ip netns exec ns-red ip route show
```

**Output:**
```
10.0.1.0/24 dev veth-red proto kernel scope link src 10.0.1.2
```

ns-red solo sabe sobre la subnet 10.0.1.0/24. No tiene idea de cómo llegar a 10.0.3.0/24.

### 6. Agregar Default Gateway en los Hosts
```bash
# ns-red usa al router (10.0.1.1) como gateway
sudo ip netns exec ns-red ip route add default via 10.0.1.1

# ns-green usa al router (10.0.3.1) como gateway
sudo ip netns exec ns-green ip route add default via 10.0.3.1
```

**Verificar las routing tables:**
```bash
sudo ip netns exec ns-red ip route show
```

**Ahora deberías ver:**
```
default via 10.0.1.1 dev veth-red
10.0.1.0/24 dev veth-red proto kernel scope link src 10.0.1.2
```

La línea `default via 10.0.1.1` dice: "Para cualquier destino desconocido, enviar al router".

### 7. Intentar Ping de Nuevo (Todavía Falla)
```bash
sudo ip netns exec ns-red ping -c 2 10.0.3.2
```

Esta vez no dice "Network unreachable". Simplemente timeout (no hay respuesta).

**¿Por qué?** El paquete ahora **llega** al router, pero el router lo descarta porque `ip_forward=0`.

**Capturá el tráfico para verlo:**
```bash
# Terminal 1: Capturar en la interfaz del router hacia ns-red
sudo ip netns exec ns-router tcpdump -i veth-red-router -n icmp

# Terminal 2: Hacer ping
sudo ip netns exec ns-red ping -c 2 10.0.3.2
```

**Vas a ver:**
```
ICMP echo request, 10.0.1.2 > 10.0.3.2
(pero NO hay echo reply)
```

El paquete llega al router, pero **no sale** por veth-green-rt.

### 8. Habilitar IP Forwarding 
```bash
# Verificar estado actual
sudo ip netns exec ns-router sysctl net.ipv4.ip_forward
# Output: net.ipv4.ip_forward = 0

# Habilitarlo
sudo ip netns exec ns-router sysctl -w net.ipv4.ip_forward=1
```

### 9. Momento de la verdad 
```bash
sudo ip netns exec ns-red ping -c 4 10.0.3.2
```

**Output esperado:**
```
PING 10.0.3.2 (10.0.3.2) 56(84) bytes of data.
64 bytes from 10.0.3.2: icmp_seq=1 ttl=63 time=0.075 ms
64 bytes from 10.0.3.2: icmp_seq=2 ttl=63 time=0.069 ms
64 bytes from 10.0.3.2: icmp_seq=3 ttl=63 time=0.065 ms
64 bytes from 10.0.3.2: icmp_seq=4 ttl=63 time=0.072 ms
```

**¡FUNCIONA!** 

**Fijate en `ttl=63`** - Esto prueba que el paquete pasó por el router (que decrementó el TTL de 64 a 63).

**Ping inverso (verificación):**
```bash
sudo ip netns exec ns-green ping -c 4 10.0.1.2
```

También funciona, también con `ttl=63`.

## Experimentos de Debugging

### Experimento 1: Ver el Packet Flow Completo

Vamos a capturar tráfico en **ambas interfaces del router** simultáneamente para ver el paquete "atravesando" el router.
```bash
# Terminal 1: Capturar en veth-red-router (entrada desde ns-red)
sudo ip netns exec ns-router tcpdump -i veth-red-router -n -v icmp

# Terminal 2: Capturar en veth-green-rt (salida hacia ns-green)
sudo ip netns exec ns-router tcpdump -i veth-green-rt -n -v icmp

# Terminal 3: Hacer ping
sudo ip netns exec ns-red ping -c 2 10.0.3.2
```

**Terminal 1 (entrada) muestra:**
```
10.0.1.2 > 10.0.3.2: ICMP echo request, id 1234, seq 1, length 64, ttl 64
10.0.3.2 > 10.0.1.2: ICMP echo reply, id 1234, seq 1, length 64, ttl 64
```

**Terminal 2 (salida) muestra:**
```
10.0.1.2 > 10.0.3.2: ICMP echo request, id 1234, seq 1, length 64, ttl 63
10.0.3.2 > 10.0.1.2: ICMP echo reply, id 1234, seq 1, length 64, ttl 63
```

**Observaciones clave:**
1. El **mismo paquete** (mismo id, mismo seq) aparece en ambas interfaces
2. El **TTL se decrementó** de 64 a 63
3. Las **IPs source y destination NO cambiaron** (no es NAT, solo routing)

**Flujo completo:**
```mermaid
sequenceDiagram
    participant Red as ns-red<br/>10.0.1.2
    participant R_in as Router<br/>veth-red-router
    participant R_out as Router<br/>veth-green-rt
    participant Green as ns-green<br/>10.0.3.2
    
    Note over Red: ping 10.0.3.2
    Red->>R_in: ICMP request<br/>src=10.0.1.2 dst=10.0.3.2<br/>TTL=64
    
    Note over R_in,R_out: ip_forward=1<br/>Routing table lookup<br/>10.0.3.0/24 → veth-green-rt
    Note over R_in,R_out: TTL-- (64→63)
    
    R_out->>Green: ICMP request<br/>src=10.0.1.2 dst=10.0.3.2<br/>TTL=63
    
    Green->>R_out: ICMP reply<br/>src=10.0.3.2 dst=10.0.1.2<br/>TTL=64
    
    Note over R_in,R_out: TTL-- (64→63)
    
    R_in->>Red: ICMP reply<br/>src=10.0.3.2 dst=10.0.1.2<br/>TTL=63
```

### Experimento 2: Deshabilitar IP Forwarding y Ver el Problema
```bash
# Deshabilitar
sudo ip netns exec ns-router sysctl -w net.ipv4.ip_forward=0

# Capturar tráfico en ambas interfaces
# Terminal 1
sudo ip netns exec ns-router tcpdump -i veth-red-router -n icmp
# Terminal 2
sudo ip netns exec ns-router tcpdump -i veth-green-rt -n icmp

# Terminal 3: Hacer ping
sudo ip netns exec ns-red ping -c 2 10.0.3.2
```

**Terminal 1 (entrada): VES paquetes llegando** 
**Terminal 2 (salida): NO VES paquetes saliendo** 

El router recibe el paquete pero lo descarta silenciosamente porque `ip_forward=0`.

**Volver a habilitar:**
```bash
sudo ip netns exec ns-router sysctl -w net.ipv4.ip_forward=1
```

### Experimento 3: Ver las Routing Tables del Router

El router consulta su routing table para decidir por dónde forwardear cada paquete.
```bash
sudo ip netns exec ns-router ip route show
```

**Output:**
```
10.0.1.0/24 dev veth-red-router proto kernel scope link src 10.0.1.1
10.0.3.0/24 dev veth-green-rt proto kernel scope link src 10.0.3.1
```

**Cuando llega un paquete con destino 10.0.3.2:**

1. Router consulta tabla: ¿10.0.3.2 cae en alguna ruta?
2. Match: `10.0.3.0/24 dev veth-green-rt`
3. Forwardea por `veth-green-rt`

**Cuando llega un paquete con destino 10.0.1.2:**

1. Router consulta tabla: ¿10.0.1.2 cae en alguna ruta?
2. Match: `10.0.1.0/24 dev veth-red-router`
3. Forwardea por `veth-red-router`

Estas rutas fueron agregadas **automáticamente** por el kernel cuando asignaste las IPs (`proto kernel`).

### Experimento 4: Traceroute para Ver el Hop

Traceroute muestra todos los routers por los que pasa un paquete.
```bash
sudo ip netns exec ns-red traceroute 10.0.3.2
```

**Output esperado:**
```
traceroute to 10.0.3.2 (10.0.3.2), 30 hops max, 60 byte packets
 1  10.0.1.1 (10.0.1.1)  0.123 ms  0.045 ms  0.038 ms
 2  10.0.3.2 (10.0.3.2)  0.089 ms  0.067 ms  0.053 ms
```

**Interpretación:**
- **Hop 1**: El router (10.0.1.1)
- **Hop 2**: El destino (10.0.3.2)

Solo hay un router en el medio, por eso solo hay 2 hops.

**¿Cómo funciona traceroute?**

Envía paquetes con TTL incremental:
1. Primer paquete: TTL=1 → muere en el router → router envía "Time Exceeded" → descubre hop 1
2. Segundo paquete: TTL=2 → llega al destino → descubre hop 2

### Experimento 5: Borrar el Default Gateway y Ver el Error
```bash
# Borrar el default gateway de ns-red
sudo ip netns exec ns-red ip route del default

# Intentar ping
sudo ip netns exec ns-red ping -c 1 10.0.3.2
```

**Error:**
```
ping: connect: Network is unreachable
```

Volvemos al error original porque ns-red no sabe cómo llegar a 10.0.3.0/24.

**Ver la routing table:**
```bash
sudo ip netns exec ns-red ip route show
```

Solo tiene:
```
10.0.1.0/24 dev veth-red proto kernel scope link src 10.0.1.2
```

Sin el default gateway, solo puede llegar a su subnet local.

**Restaurar:**
```bash
sudo ip netns exec ns-red ip route add default via 10.0.1.1
```

### Experimento 6: Agregar Ruta Específica (Sin Default Gateway)

En vez de usar un default gateway para "todo", podés agregar una ruta específica solo para la subnet de destino.
```bash
# Borrar default gateway
sudo ip netns exec ns-red ip route del default

# Agregar ruta específica a 10.0.3.0/24
sudo ip netns exec ns-red ip route add 10.0.3.0/24 via 10.0.1.1

# Ping funciona
sudo ip netns exec ns-red ping -c 2 10.0.3.2
```

**Diferencia:**
- **Default gateway**: "Para TODO lo que no conozco, usar este router"
- **Ruta específica**: "Para esta subnet en particular, usar este router"

En producción, se usan rutas específicas cuando tenés múltiples routers y querés controlar exactamente qué tráfico va por dónde.

**Routing table ahora:**
```bash
sudo ip netns exec ns-red ip route show
```

Output:
```
10.0.1.0/24 dev veth-red proto kernel scope link src 10.0.1.2
10.0.3.0/24 via 10.0.1.1 dev veth-red
```

**Restaurar default gateway para los próximos experimentos:**
```bash
sudo ip netns exec ns-red ip route del 10.0.3.0/24
sudo ip netns exec ns-red ip route add default via 10.0.1.1
```

### Experimento 7: MTU y Fragmentación a Través del Router
```bash
# Ping con paquete grande
sudo ip netns exec ns-red ping -c 1 -s 1400 10.0.3.2

# Ping con paquete MUY grande y Don't Fragment
sudo ip netns exec ns-red ping -c 1 -s 3000 -M do 10.0.3.2
```

Si el MTU del router fuera más pequeño que el paquete, verías fragmentación o "Packet too large" errors.

En nuestro lab, todos los veth pairs tienen MTU=1500 por defecto, así que paquetes hasta ~1472 bytes (1500 - 28 bytes de headers) funcionan sin fragmentar.

## Preguntas de Comprensión

### 1. ¿Por qué el TTL es 63 y no 64?

<details>
<summary>Ver respuesta</summary>

Cuando ns-red envía el ping, el paquete comienza con TTL=64 (valor por defecto en Linux).

**Flujo:**
1. ns-red envía: TTL=64
2. Paquete llega al router (ns-router)
3. Router decrementa: TTL=63
4. Router forwardea a ns-green
5. ns-green recibe: TTL=63

**Si el TTL fuera 64**, significaría que el paquete NO pasó por ningún router (comunicación directa), lo cual sería imposible dado que están en subnets diferentes.

El TTL=63 es la **prueba** de que hubo routing.

</details>

### 2. ¿Qué pasa si el TTL llega a 0?

<details>
<summary>Ver respuesta</summary>

Si un router recibe un paquete con TTL=1:
1. Decrementa: TTL=0
2. **Descarta el paquete**
3. Envía un mensaje ICMP "Time Exceeded" al origen

Esto previene loops infinitos. Si hay un routing loop (A→B→C→A→B→...), el paquete eventualmente alcanza TTL=0 y se descarta.

**Traceroute** usa este comportamiento intencionalmente para descubrir routers en el camino.

</details>

### 3. ¿Por qué necesitamos default gateway en los hosts pero no en el router?

<details>
<summary>Ver respuesta</summary>

**Hosts (ns-red, ns-green):**
- Solo tienen una interfaz de red
- Solo conocen su subnet local
- Para cualquier otra red, **deben** usar un gateway

**Router (ns-router):**
- Tiene múltiples interfaces en diferentes subnets
- Tiene rutas directas a todas las subnets conectadas
- No necesita default gateway porque **él ES el gateway**

Si el router necesitara alcanzar Internet u otra red no conectada directamente, entonces SÍ necesitaría un default gateway apuntando a otro router más arriba (upstream router).

</details>

### 4. ¿Cuál es la diferencia entre un router y un bridge en términos de broadcast?

<details>
<summary>Ver respuesta</summary>

**Bridge (Layer 2):**
- Forwardea broadcasts a todos los puertos
- Todos los hosts están en el **mismo broadcast domain**
- Un broadcast ARP desde ns-red llega a ns-blue y ns-green

**Router (Layer 3):**
- **NO** forwardea broadcasts
- Cada subnet es un **broadcast domain separado**
- Un broadcast desde ns-red (10.0.1.0/24) NO llega a ns-green (10.0.3.0/24)

Esto es una ventaja de los routers - limitan el alcance de los broadcasts, reduciendo tráfico innecesario.

</details>

### 5. ¿Qué pasa si hay dos rutas para el mismo destino?

<details>
<summary>Ver respuesta</summary>

El kernel elige la ruta **más específica** (longest prefix match).

Ejemplo:
```
10.0.0.0/8 via 192.168.1.1    # Ruta genérica
10.0.3.0/24 via 10.0.1.1      # Ruta específica
```

Para un paquete a 10.0.3.2:
- Ambas rutas hacen match
- 10.0.3.0/24 es más específica (/24 vs /8)
- Se usa la ruta vía 10.0.1.1

Si hay dos rutas con la **misma especificidad**, se usa la que tenga menor **métrica** (costo). Si la métrica es igual, Linux hace load balancing (ECMP - Equal Cost Multi-Path).

</details>

## Aplicaciones Reales

Este lab replica exactamente cómo funcionan:

### 1. Router Hogareño
```
[Dispositivos en LAN: 192.168.1.0/24]
            ↓
    [Router: 192.168.1.1]
            ↓ (NAT)
        [Internet]
```

Tu router tiene:
- Una interfaz interna (LAN) en 192.168.1.0/24
- Una interfaz externa (WAN) con IP pública
- `ip_forward=1` habilitado
- Default gateway apuntando al ISP

### 2. Kubernetes Nodes

En Kubernetes, cada pod tiene su propia IP. Los pods en diferentes nodos están en subnets diferentes y se comunican via routing:
```
[Pod A: 10.244.1.5] en Node 1
         ↓
[Node 1: routing]
         ↓
     [Network]
         ↓
[Node 2: routing]
         ↓
[Pod B: 10.244.2.8] en Node 2
```

Cada node tiene `ip_forward=1` y rutas configuradas (por el CNI plugin) para alcanzar las subnets de pods en otros nodes.

### 3. Cloud Virtual Private Cloud (VPC)

En AWS/GCP/Azure:
```
[Subnet A: 10.0.1.0/24]
         ↓
[Route Table: 10.0.3.0/24 → igw-xxxxx]
         ↓
[Internet Gateway]
         ↓
[Subnet B: 10.0.3.0/24] (en otra AZ)
```

Los route tables configuran exactamente lo mismo que hicimos con `ip route`.

## Troubleshooting Común

### "Network is unreachable"

**Causa 1**: No hay default gateway configurado.
```bash
sudo ip netns exec ns-red ip route show
# Si no ves "default via ...", agregalo
sudo ip netns exec ns-red ip route add default via 10.0.1.1
```

**Causa 2**: El gateway está inalcanzable (interfaz DOWN o IP incorrecta).
```bash
# Verificar que el router responde
sudo ip netns exec ns-red ping -c 1 10.0.1.1
```

### Ping timeout (no "unreachable")

**Causa más común**: `ip_forward=0` en el router.
```bash
# Verificar
sudo ip netns exec ns-router sysctl net.ipv4.ip_forward

# Si es 0, habilitarlo
sudo ip netns exec ns-router sysctl -w net.ipv4.ip_forward=1
```

### TTL=64 en vez de TTL=63

**Causa**: El paquete no está pasando por el router - algo en la configuración está mal.

**Diagnóstico:**
```bash
# Verificar que los hosts están en subnets DIFERENTES
sudo ip netns exec ns-red ip addr show veth-red
sudo ip netns exec ns-green ip addr show veth-green

# Deberían estar en 10.0.1.0/24 y 10.0.3.0/24 respectivamente
# Si están en la MISMA subnet, el kernel puede hacer ARP directo
```

**Posible problema**: Ambos hosts en la misma subnet (ej: ambos en 10.0.1.0/24).

Si están en la misma subnet, el kernel de ns-red dice: "10.0.1.2 está on-link, puedo hacer ARP directo", y ni siquiera usa el router. Por eso el TTL no se decrementa.

**Solución**: Asegurate de que las subnets sean diferentes (10.0.1.0/24 y 10.0.3.0/24).

### "Destination Host Unreachable" desde la IP local

Ejemplo:
```
From 10.0.1.2 icmp_seq=1 Destination Host Unreachable
```

**Causa**: El host no pudo hacer ARP para el gateway.

**Diagnóstico:**
```bash
# Ver la tabla ARP
sudo ip netns exec ns-red ip neigh show

# Si el gateway aparece como FAILED:
# 10.0.1.1 dev veth-red FAILED

# Verificar que el router responde
sudo ip netns exec ns-red arping -I veth-red -c 2 10.0.1.1
```

**Solución**: 
- Verificar que la interfaz del router hacia ese host está UP
- Verificar que la IP del gateway es correcta

## Limpieza
```bash
sudo ./cleanup.sh
```

El script borra:
1. Los tres namespaces (ns-red, ns-green, ns-router)
2. Los veth pairs se borran automáticamente al borrar los namespaces
3. Las rutas y configuraciones de IP forwarding se resetean

## Próximo Lab

En el **Lab 04: NAT e Internet Access** (próximamente), vamos a hacer que los namespaces puedan alcanzar el Internet real usando **SNAT (Source NAT)** con iptables.

Ahí vas a aprender:
- Cómo funcionan los routers hogareños con NAT
- Cómo Kubernetes implementa Services de tipo NodePort
- Connection tracking (conntrack)
- Masquerading con iptables

## Referencias

- [IP Forwarding in Linux](https://www.kernel.org/doc/Documentation/networking/ip-sysctl.txt)
- [Linux Routing Tables](https://www.kernel.org/doc/html/latest/networking/routing.html)
- [Understanding TTL](https://en.wikipedia.org/wiki/Time_to_live)
- [How Routers Work](https://www.cs.princeton.edu/courses/archive/fall06/cos561/papers/routers.pdf)
