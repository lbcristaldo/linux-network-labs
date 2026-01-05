# Lab 02: Bridge Network (Virtual Switch)

## Motivos

Entender cómo funciona un **bridge Linux** (switch virtual de Layer 2). Vamos a conectar tres namespaces a un bridge central, permitiendo que todos se comuniquen entre sí, similar a cómo funciona un switch Ethernet en una red física.

Este es el mecanismo que usa Docker por defecto para conectar contenedores en el mismo host (el bridge `docker0`).

## Topología
```mermaid
graph TB
    subgraph "Root Namespace"
        BR[br0<br/>Bridge/Switch]
    end
    
    subgraph "ns-red"
        VR[veth-red<br/>10.0.2.1/24]
    end
    
    subgraph "ns-blue"
        VB[veth-blue<br/>10.0.2.2/24]
    end
    
    subgraph "ns-green"
        VG[veth-green<br/>10.0.2.3/24]
    end
    
    VR -->|veth-red-br| BR
    VB -->|veth-blue-br| BR
    VG -->|veth-green-br| BR
    
    style BR fill:#90EE90
    style VR fill:#ffcccc
    style VB fill:#ccccff
    style VG fill:#ccffcc
```

**Nota importante**: Cada namespace tiene **dos extremos** de veth pair:
- Un extremo dentro del namespace (veth-red, veth-blue, veth-green)
- El otro extremo conectado al bridge en root namespace (veth-red-br, veth-blue-br, veth-green-br)

## Conceptos Clave

### Bridge Linux (Switch Virtual)

Un bridge es un dispositivo de **Layer 2** que conecta múltiples segmentos de red. Funciona exactamente como un switch Ethernet físico:

1. **Aprende direcciones MAC** observando el tráfico
2. **Forwardea frames** solo al puerto donde está el destino
3. **Hace broadcast** cuando no sabe dónde está el destino
```mermaid
sequenceDiagram
    participant Red as ns-red
    participant BR as Bridge
    participant Blue as ns-blue
    participant Green as ns-green
    
    Note over BR: MAC learning table vacía
    
    Red->>BR: Frame con src MAC: aa:bb:cc
    Note over BR: Aprende: aa:bb:cc está en puerto veth-red-br
    
    BR->>Blue: Forward (broadcast a todos)
    BR->>Green: Forward (broadcast a todos)
    
    Blue->>BR: Reply con src MAC: dd:ee:ff
    Note over BR: Aprende: dd:ee:ff está en puerto veth-blue-br
    
    Red->>BR: Otro frame a dd:ee:ff
    Note over BR: Ya sé dónde está dd:ee:ff
    BR->>Blue: Forward solo a Blue (unicast)
    Note over Green: Green NO recibe este frame
```

### Diferencia entre Bridge y Router

| Bridge (Layer 2) | Router (Layer 3) |
|-----------------|------------------|
| Opera con direcciones MAC | Opera con direcciones IP |
| Forwardea frames | Forwardea paquetes |
| Transparente a las IPs | Modifica headers IP (decrementa TTL) |
| Todos los hosts en la misma subnet | Conecta subnets diferentes |
| No requiere configuración en los hosts | Hosts necesitan conocer el gateway |

## Instalación Rápida
```bash
cd labs/02-bridge-network
sudo ./setup.sh

# Verificar conectividad
sudo ip netns exec ns-red ping -c 2 10.0.2.2    # ns-red → ns-blue
sudo ip netns exec ns-red ping -c 2 10.0.2.3    # ns-red → ns-green
sudo ip netns exec ns-blue ping -c 2 10.0.2.3   # ns-blue → ns-green
```

## Paso a Paso Manual

### 1. Crear los Namespaces
```bash
sudo ip netns add ns-red
sudo ip netns add ns-blue
sudo ip netns add ns-green

# Habilitar loopback en cada uno
sudo ip netns exec ns-red ip link set lo up
sudo ip netns exec ns-blue ip link set lo up
sudo ip netns exec ns-green ip link set lo up
```

### 2. Crear el Bridge
```bash
# Crear el bridge
sudo ip link add br0 type bridge

# Verificar que existe
ip link show br0
```

**Output esperado:**
```
11: br0: <BROADCAST,MULTICAST> mtu 1500 qdisc noop state DOWN mode DEFAULT
    link/ether e2:dd:59:a6:c1:9b brd ff:ff:ff:ff:ff:ff
```

Nota el estado `DOWN` - lo vamos a levantar después de conectar todas las interfaces.

### 3. Conectar ns-red al Bridge
```bash
# Crear veth pair
sudo ip link add veth-red type veth peer name veth-red-br

# Mover un extremo a ns-red
sudo ip link set veth-red netns ns-red

# Conectar el otro extremo al bridge
sudo ip link set veth-red-br master br0

# Asignar IP en ns-red
sudo ip netns exec ns-red ip addr add 10.0.2.1/24 dev veth-red

# Levantar ambas interfaces
sudo ip netns exec ns-red ip link set veth-red up
sudo ip link set veth-red-br up
```

**¿Qué hace `master br0`?** Le dice al kernel: "Esta interfaz ahora es un **puerto** del bridge br0". A partir de ese momento, todos los frames que lleguen a veth-red-br serán procesados por el bridge.

### 4. Conectar ns-blue al Bridge
```bash
sudo ip link add veth-blue type veth peer name veth-blue-br
sudo ip link set veth-blue netns ns-blue
sudo ip link set veth-blue-br master br0
sudo ip netns exec ns-blue ip addr add 10.0.2.2/24 dev veth-blue
sudo ip netns exec ns-blue ip link set veth-blue up
sudo ip link set veth-blue-br up
```

### 5. Conectar ns-green al Bridge
```bash
sudo ip link add veth-green type veth peer name veth-green-br
sudo ip link set veth-green netns ns-green
sudo ip link set veth-green-br master br0
sudo ip netns exec ns-green ip addr add 10.0.2.3/24 dev veth-green
sudo ip netns exec ns-green ip link set veth-green up
sudo ip link set veth-green-br up
```

### 6. Levantar el Bridge
```bash
sudo ip link set br0 up
```

### 7. Verificar la Configuración
```bash
# Ver el estado del bridge
ip link show br0

# Ver qué interfaces están conectadas al bridge
bridge link show
```

**Output esperado:**
```
12: veth-red-br@if13: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 master br0 state forwarding
14: veth-blue-br@if15: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 master br0 state forwarding
16: veth-green-br@if17: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 master br0 state forwarding
```

**`state forwarding`**: Significa que el bridge está activamente forwardeando tráfico por ese puerto.

## Verificación: Conectividad Full-Mesh

Todos los namespaces deberían poder comunicarse entre sí:
```bash
# ns-red → ns-blue
sudo ip netns exec ns-red ping -c 3 10.0.2.2

# ns-red → ns-green
sudo ip netns exec ns-red ping -c 3 10.0.2.3

# ns-blue → ns-green
sudo ip netns exec ns-blue ping -c 3 10.0.2.3
```

**Flujo de conectividad:**
```mermaid
graph LR
    Red[ns-red<br/>10.0.2.1] <-->|veth pair| BR[br0<br/>Bridge]
    Blue[ns-blue<br/>10.0.2.2] <-->|veth pair| BR
    Green[ns-green<br/>10.0.2.3] <-->|veth pair| BR
    
    Red -.->|puede hacer ping| Blue
    Red -.->|puede hacer ping| Green
    Blue -.->|puede hacer ping| Green
```

## Experimentos de Debugging

### Experimento 1: Ver el MAC Learning del Bridge

El bridge mantiene una **Forwarding Database (FDB)** donde guarda qué MACs están en qué puertos.
```bash
# Ver la tabla de forwarding del bridge
bridge fdb show br br0
```

**Output inicial (después de hacer pings):**
```
22:38:0b:cd:03:d7 dev veth-red-br master br0
3e:f2:68:27:a1:bb dev veth-blue-br master br0
22:77:d5:61:d6:2a dev veth-green-br master br0
```

Cada entrada indica: "La MAC X está detrás del puerto Y".

**Ahora vamos a ver el learning en acción:**
```bash
# Limpiar la FDB (resetear el learning)
sudo ip link set br0 down
sudo ip link set br0 up

# Ver la tabla (debería estar casi vacía)
bridge fdb show br br0

# Hacer ping desde ns-red a ns-blue
sudo ip netns exec ns-red ping -c 1 10.0.2.2

# Ver la tabla de nuevo
bridge fdb show br br0
```

**¿Qué pasó?**
1. Cuando ns-red envió el primer frame (ARP request), el bridge aprendió la MAC de veth-red
2. Como no sabía dónde estaba 10.0.2.2, hizo **broadcast** del ARP a todos los puertos
3. ns-blue respondió con ARP reply
4. El bridge aprendió la MAC de veth-blue
5. Ahora tiene ambas MACs en su tabla

**Hacé ping de nuevo:**
```bash
sudo ip netns exec ns-red ping -c 1 10.0.2.2
```

Esta vez el bridge **no** hace broadcast - sabe exactamente que la MAC de ns-blue está en veth-blue-br, así que envía el frame solo ahí. Esto es más eficiente.

### Experimento 2: Capturar el Broadcast Flood

Cuando el bridge no sabe dónde está un destino, hace **broadcast flood** (envía el frame a todos los puertos).
```bash
# Terminal 1: Capturar en veth-blue-br
sudo tcpdump -i veth-blue-br -n arp

# Terminal 2: Capturar en veth-green-br
sudo tcpdump -i veth-green-br -n arp

# Terminal 3: Limpiar ARP cache y hacer ping desde ns-red
sudo ip netns exec ns-red ip neigh flush all
sudo ip netns exec ns-red ping -c 1 10.0.2.2
```

**Vas a ver el ARP request en AMBAS capturas** (veth-blue-br Y veth-green-br), aunque ns-green no tiene nada que ver con la comunicación. Esto es el broadcast flood.

**Después del ARP reply, hacé ping de nuevo:**
```bash
sudo ip netns exec ns-red ping -c 1 10.0.2.2
```

Esta vez, en veth-green-br **NO vas a ver tráfico ICMP**. El bridge ya sabe que la MAC de 10.0.2.2 está en veth-blue-br, así que solo envía ahí (unicast).

### Experimento 3: Desconectar un Puerto del Bridge

¿Qué pasa si sacás una interfaz del bridge?
```bash
# Sacar veth-green-br del bridge
sudo ip link set veth-green-br nomaster

# Verificar
bridge link show
# veth-green-br ya NO aparece en la lista

# Intentar ping desde ns-red a ns-green
sudo ip netns exec ns-red ping -c 2 10.0.2.3
```

**Resultado:** Timeout. ns-green ya no puede recibir tráfico porque su puerto fue desconectado del bridge.

**Reconectar:**
```bash
sudo ip link set veth-green-br master br0
sudo ip netns exec ns-red ping -c 2 10.0.2.3
# Funciona de nuevo
```

### Experimento 4: Bridge con IP Propia (Layer 3 Bridge)

Un bridge puede tener su propia dirección IP, permitiendo que el namespace root se comunique con los namespaces conectados.
```bash
# Asignar IP al bridge
sudo ip addr add 10.0.2.254/24 dev br0

# Ping desde el host al namespace
ping -c 2 10.0.2.1

# Ping desde namespace al host
sudo ip netns exec ns-red ping -c 2 10.0.2.254
```

**¿Cuándo es útil esto?**
- Para que el host pueda acceder directamente a servicios en los namespaces
- Para debugging (hacer ping desde el host sin entrar al namespace)
- En setups de Docker, esto permite que tu laptop acceda a contenedores

**Diagrama con IP en el bridge:**
```mermaid
graph TB
    subgraph "Root Namespace"
        Host[Host: 10.0.2.254/24]
        BR[br0<br/>Bridge]
        Host ---|has IP| BR
    end
    
    subgraph "ns-red"
        VR[veth-red<br/>10.0.2.1/24]
    end
    
    subgraph "ns-blue"
        VB[veth-blue<br/>10.0.2.2/24]
    end
    
    VR -->|veth-red-br| BR
    VB -->|veth-blue-br| BR
    
    Host -.->|can ping| VR
    Host -.->|can ping| VB
```

### Experimento 5: Ver el Estado de los Puertos del Bridge

El bridge mantiene estado sobre cada puerto (similar a Spanning Tree Protocol en switches físicos).
```bash
# Ver estado detallado de cada puerto
bridge -d link show
```

**Output:**
```
12: veth-red-br@if13: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 master br0 state forwarding priority 32 cost 2
```

- `state forwarding`: El puerto está activamente forwardeando tráfico
- `priority 32`: Prioridad para STP (Spanning Tree Protocol)
- `cost 2`: Costo de este link para cálculos de STP

**Otros estados posibles:**
- `disabled`: Puerto administrativamente deshabilitado
- `blocking`: STP bloqueó el puerto para prevenir loops
- `listening`: Estado transitorio de STP
- `learning`: Aprendiendo MACs pero no forwardeando tráfico todavía

### Experimento 6: Simular un Loop de Red (Avanzado)

⚠️ **Cuidado**: Esto puede generar mucho tráfico. Solo hacelo en un lab aislado.

Un loop de red ocurre cuando hay dos caminos entre dos switches, causando broadcast storms.
```bash
# Crear un segundo bridge
sudo ip link add br1 type bridge

# Conectar veth-red-br a AMBOS bridges
sudo ip link set veth-red-br master br0
# Esto NO va a funcionar - una interfaz no puede estar en dos bridges

# En vez, crear dos veth pairs conectando los bridges
sudo ip link add veth-br0-br1 type veth peer name veth-br1-br0
sudo ip link set veth-br0-br1 master br0
sudo ip link set veth-br1-br0 master br1
sudo ip link set veth-br0-br1 up
sudo ip link set veth-br1-br0 up
sudo ip link set br1 up

# Conectar veth-red-br también a br1
# (necesitarías crear otra interfaz)
```

En una red real sin STP habilitado, esto causaría un broadcast storm que saturaría la red. Linux bridges tienen STP deshabilitado por defecto, así que tendrías que habilitarlo:
```bash
sudo ip link set br0 type bridge stp_state 1
sudo ip link set br1 type bridge stp_state 1
```

**No ejecutes este experimento a menos que entiendas completamente qué estás haciendo.** Es solo para mostrar por qué STP existe.

## Preguntas de Comprensión

### 1. ¿Cuál es la diferencia fundamental entre un bridge y un router?

<details>
<summary>Ver respuesta</summary>

**Bridge (Layer 2)**:
- Opera con direcciones MAC
- Forwardea frames Ethernet sin modificarlos
- Transparente a Layer 3 (no importan las IPs)
- Todos los hosts deben estar en la misma subnet
- No decrementa TTL

**Router (Layer 3)**:
- Opera con direcciones IP
- Forwardea paquetes IP, puede modificar headers
- Conecta subnets diferentes
- Requiere que los hosts lo conozcan como gateway
- Decrementa TTL en cada hop

**Analogía**: Un bridge es como un hub o un cable splitter - solo conecta cables. Un router es como una oficina de correos - lee direcciones y decide a dónde enviar cada paquete.

</details>

### 2. ¿Cómo "aprende" un bridge las direcciones MAC?

<details>
<summary>Ver respuesta</summary>

**Proceso de learning:**

1. Frame llega por un puerto
2. Bridge mira la **source MAC** del frame
3. Registra: "La MAC X está detrás del puerto Y"
4. Guarda esto en su Forwarding Database (FDB)
5. Para el **destination MAC**:
   - Si está en la FDB → forward solo a ese puerto (unicast)
   - Si NO está en la FDB → forward a todos los puertos excepto el de origen (flood)

Este proceso es **automático y dinámico**. Las entradas en la FDB expiran después de ~5 minutos de inactividad (configurable).

</details>

### 3. ¿Por qué el bridge hace broadcast del primer ARP request pero no de los siguientes ICMP packets?

<details>
<summary>Ver respuesta</summary>

**Primera vez (ARP request):**
- ns-red envía ARP request preguntando "¿Quién tiene 10.0.2.2?"
- Este es un **broadcast** (destination MAC: ff:ff:ff:ff:ff:ff)
- El bridge, al ver broadcast, lo envía a todos los puertos
- ns-blue responde con ARP reply
- Ahora el bridge conoce las MACs de ambos

**Segunda vez (ICMP echo request):**
- ns-red ya tiene la MAC de ns-blue en su ARP cache
- El frame ICMP es **unicast** (destination MAC específica)
- El bridge ya sabe dónde está esa MAC (en veth-blue-br)
- Envía el frame solo a ese puerto

**Key point**: Broadcast siempre va a todos. Unicast solo va al puerto correcto si el bridge ya aprendió esa MAC.

</details>

### 4. ¿Puede un bridge conectar hosts en subnets diferentes?

<details>
<summary>Ver respuesta</summary>

**Técnicamente sí, pero no funciona como esperarías.**

Si ponés ns-red en 10.0.2.1/24 y ns-blue en 192.168.1.2/24:
- El bridge puede forwardear frames entre ellos (Layer 2 funciona)
- Pero los hosts no se comunican porque sus kernels dicen "esa IP no está en mi subnet, necesito un gateway"
- Como no hay gateway configurado, falla

**Para conectar subnets diferentes necesitás un router (Layer 3), no un bridge (Layer 2).**

Esto lo veremos en el próximo lab.

</details>

### 5. ¿Qué pasa si dos interfaces en el mismo bridge tienen la misma MAC address?

<details>
<summary>Ver respuesta</summary>

**Problema**: El bridge no puede distinguir entre ellas. Su FDB dirá "MAC X está en puerto Y", pero cuando llega un frame desde otra interfaz con la misma MAC X, se confunde.

**Consecuencias:**
- Tráfico puede ir al puerto equivocado
- La entrada en FDB se actualiza constantemente (flapping)
- Comportamiento impredecible

**En la práctica**: Linux asigna MACs aleatorias únicas a cada veth pair, así que esto no pasa a menos que lo fuerces manualmente.

</details>

## Comparación con Docker

Docker usa exactamente este mecanismo:
```bash
# Ver el bridge de Docker
ip link show docker0

# Ver qué contenedores están conectados
docker network inspect bridge
```

Cada contenedor tiene un veth pair, con un extremo en el namespace del contenedor y el otro conectado al bridge `docker0`. Idéntico a lo que hicimos en este lab.

**Diferencia principal**: Docker agrega automáticamente reglas de iptables para NAT, permitiendo que los contenedores accedan a Internet. Eso lo veremos en el Lab 04.

## Troubleshooting Común

### "Cannot enslave veth-red-br to br0"

**Causa**: La interfaz ya tiene una IP asignada o está en otro bridge.

**Solución**:
```bash
# Quitar IP si tiene
sudo ip addr flush dev veth-red-br
# Sacar de otro bridge si está
sudo ip link set veth-red-br nomaster
# Ahora conectar a br0
sudo ip link set veth-red-br master br0
```

### Ping funciona entre ns-red y ns-blue pero no con ns-green

**Diagnóstico**:
```bash
# ¿Está veth-green-br conectado al bridge?
bridge link show | grep green

# ¿Está la interfaz UP?
ip link show veth-green-br
sudo ip netns exec ns-green ip link show veth-green

# ¿Tiene la IP correcta?
sudo ip netns exec ns-green ip addr show veth-green
```

### El bridge no aparece con "ip link show"

**Causa**: No lo creaste o lo borraste.

**Verificar**:
```bash
ip link show type bridge
```

Si no aparece, crealo de nuevo:
```bash
sudo ip link add br0 type bridge
sudo ip link set br0 up
```

## Limpieza
```bash
sudo ./cleanup.sh
```

El script borra:
1. Los namespaces (y todas sus interfaces)
2. El bridge br0
3. Los veth pairs quedan automáticamente borrados al borrar los namespaces

## Próximo Lab

En el [Lab 03: Router Lab](../03-router-lab/), vamos a crear un **router** que conecta dos subnets completamente diferentes. Ahí aprenderás sobre IP forwarding, routing tables, y cómo los paquetes viajan entre redes.

## Referencias

- [Linux Bridge Documentation](https://wiki.linuxfoundation.org/networking/bridge)
- [bridge command man page](https://man7.org/linux/man-pages/man8/bridge.8.html)
- [Understanding Bridge FDB](https://developers.redhat.com/blog/2018/10/22/introduction-to-linux-interfaces-for-virtual-networking#bridge)
