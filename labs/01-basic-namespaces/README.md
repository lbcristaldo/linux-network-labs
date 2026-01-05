# Lab 01: Basic Network Namespaces

## Objetivo

Entender el concepto fundamental de aislamiento de red en Linux: los **network namespaces**. Vamos a crear dos entornos de red completamente aislados y conectarlos usando un **veth pair** (virtual ethernet pair), que funciona como un cable Ethernet virtual.

Este es el mecanismo básico que usan Docker, Kubernetes, y todas las herramientas de contenedores para aislar la red de cada contenedor.

## Topología
```mermaid
graph LR
    subgraph "Root Namespace"
        direction TB
        Host[Host System]
    end
    
    subgraph "ns-red"
        direction TB
        VethRed[veth-red<br/>10.0.1.1/24]
        LoRed[lo: 127.0.0.1]
    end
    
    subgraph "ns-blue"
        direction TB
        VethBlue[veth-blue<br/>10.0.1.2/24]
        LoBlue[lo: 127.0.0.1]
    end
    
    VethRed <==>|veth pair| VethBlue
    
    style VethRed fill:#ffcccc
    style VethBlue fill:#ccccff
    style Host fill:#f0f0f0
```

## Conceptos Clave

### Network Namespace

Un network namespace es una copia completamente aislada del stack de red del kernel. Cada namespace tiene:

- Sus propias interfaces de red (veth, lo, etc.)
- Su propia tabla de routing
- Su propia tabla ARP
- Sus propias reglas de iptables
- Sus propios sockets y conexiones

Cuando un proceso se ejecuta dentro de un namespace, **solo puede ver** las interfaces y configuraciones de red de ese namespace, no las del host ni de otros namespaces.

**Analogía**: Imaginate que cada namespace es un edificio completamente separado. Aunque están en la misma ciudad (el mismo kernel), cada edificio tiene su propia red eléctrica, su propia plomería, y sus propias líneas telefónicas. Los edificios no pueden comunicarse directamente a menos que tendamos un cable entre ellos.

### Veth Pair (Virtual Ethernet Pair)

Un veth pair es como un cable Ethernet virtual. Tiene dos "puntas" (interfaces), y todo lo que escribís en una punta sale por la otra. Es un túnel bidireccional.
```mermaid
sequenceDiagram
    participant Red as ns-red<br/>(veth-red)
    participant Cable as veth pair
    participant Blue as ns-blue<br/>(veth-blue)
    
    Note over Red,Blue: Ping Request
    Red->>Cable: ICMP echo request<br/>src: 10.0.1.1<br/>dst: 10.0.1.2
    Cable->>Blue: (paquete sale por el otro extremo)
    
    Note over Red,Blue: Ping Reply
    Blue->>Cable: ICMP echo reply<br/>src: 10.0.1.2<br/>dst: 10.0.1.1
    Cable->>Red: (paquete sale por el otro extremo)
```

La característica especial del veth pair es que cada extremo puede estar en un **namespace diferente**, permitiendo la comunicación entre namespaces aislados.

## Instalación Rápida
```bash
# Clonar el repositorio (o navegar si ya lo tenés)
cd labs/01-basic-namespaces

# Ejecutar el setup
sudo ./setup.sh

# Verificar que funciona
sudo ip netns exec ns-red ping -c 3 10.0.1.2
```

## Paso a Paso Manual

Si querés entender exactamente qué hace el script de setup, seguí estos pasos:

### 1. Crear los Namespaces
```bash
sudo ip netns add ns-red
sudo ip netns add ns-blue
```

**¿Qué pasó?** El kernel creó dos nuevos network stacks completamente aislados. Podés verificarlo:
```bash
ip netns list
```

Deberías ver:
```
ns-blue
ns-red
```

### 2. Habilitar Loopback en Cada Namespace

Por defecto, incluso la interfaz loopback (`lo`) está DOWN en namespaces nuevos:
```bash
sudo ip netns exec ns-red ip link set lo up
sudo ip netns exec ns-blue ip link set lo up
```

**¿Por qué es necesario?** Sin esto, ni siquiera podés hacer ping a `127.0.0.1` (localhost) dentro del namespace. Muchas aplicaciones asumen que localhost funciona, así que siempre habilitamos `lo` primero.

Verificá que funciona:
```bash
sudo ip netns exec ns-red ping -c 2 127.0.0.1
```

### 3. Crear el Veth Pair
```bash
sudo ip link add veth-red type veth peer name veth-blue
```

**¿Qué pasó?** El kernel creó dos interfaces conectadas. Por ahora ambas están en el namespace root (el del host). Podés verlas:
```bash
ip link show | grep veth
```

Deberías ver algo como:
```
10: veth-blue@veth-red: <BROADCAST,MULTICAST,M-DOWN> ...
11: veth-red@veth-blue: <BROADCAST,MULTICAST,M-DOWN> ...
```

El `@veth-red` y `@veth-blue` indican que están conectadas entre sí (son peers).

### 4. Mover Cada Interfaz a su Namespace
```bash
sudo ip link set veth-red netns ns-red
sudo ip link set veth-blue netns ns-blue
```

**¿Qué pasó?** Cada interfaz fue movida a su namespace respectivo. Ahora **desaparecen del namespace root**:
```bash
ip link show | grep veth
# No deberías ver nada (o solo otras interfaces veth de Docker)
```

Pero están dentro de los namespaces:
```bash
sudo ip netns exec ns-red ip link show
sudo ip netns exec ns-blue ip link show
```

### 5. Asignar Direcciones IP
```bash
sudo ip netns exec ns-red ip addr add 10.0.1.1/24 dev veth-red
sudo ip netns exec ns-blue ip addr add 10.0.1.2/24 dev veth-blue
```

**¿Qué significa `/24`?** Es la notación CIDR para la máscara de subred `255.255.255.0`. Significa que los primeros 24 bits son la "red" (10.0.1) y los últimos 8 bits son el "host" (.1 o .2).

Esto le dice al kernel: "Cualquier dirección de 10.0.1.0 a 10.0.1.255 está en mi red local, puedo alcanzarla directamente sin router".

Verificá las IPs:
```bash
sudo ip netns exec ns-red ip addr show veth-red
sudo ip netns exec ns-blue ip addr show veth-blue
```

### 6. Levantar las Interfaces
```bash
sudo ip netns exec ns-red ip link set veth-red up
sudo ip netns exec ns-blue ip link set veth-blue up
```

**¿Por qué están DOWN por defecto?** Por seguridad y control. Las interfaces nuevas se crean en estado DOWN para que el administrador pueda:
1. Configurar las IPs
2. Configurar las rutas
3. Configurar el firewall
4. **Entonces** activarlas

Esto previene que fluya tráfico en una interfaz mal configurada.

Verificá el estado:
```bash
sudo ip netns exec ns-red ip link show veth-red
```

Deberías ver `state UP` en vez de `state DOWN`.

## Verificación: El Primer Ping
```bash
sudo ip netns exec ns-red ping -c 4 10.0.1.2
```

**Resultado esperado:**
```
PING 10.0.1.2 (10.0.1.2) 56(84) bytes of data.
64 bytes from 10.0.1.2: icmp_seq=1 ttl=64 time=0.068 ms
64 bytes from 10.0.1.2: icmp_seq=2 ttl=64 time=0.072 ms
64 bytes from 10.0.1.2: icmp_seq=3 ttl=64 time=0.065 ms
64 bytes from 10.0.1.2: icmp_seq=4 ttl=64 time=0.072 ms
```

**TTL=64**: Este es el Time To Live inicial. Como no hay routers en el medio, no se decrementa. Esto confirma que la comunicación es directa.

**time=0.0XX ms**: Latencia extremadamente baja porque todo está en memoria, no hay cable físico ni switches reales.

## Experimentos de Debugging

### Experimento 1: Ver el Proceso de ARP

Antes de que ns-red pueda enviar el primer paquete ICMP a ns-blue, necesita saber la **dirección MAC** de 10.0.1.2. Usa el protocolo ARP (Address Resolution Protocol) para descubrirlo.

**Flujo ARP:**
```mermaid
sequenceDiagram
    participant Red as ns-red
    participant Blue as ns-blue
    
    Note over Red: Quiero enviar ping a 10.0.1.2<br/>pero no sé su MAC address
    
    Red->>Blue: ARP Request (broadcast)<br/>"¿Quién tiene 10.0.1.2?"
    Blue->>Red: ARP Reply<br/>"Soy yo, mi MAC es 3e:f2:68..."
    
    Note over Red: Guarda en ARP cache:<br/>10.0.1.2 → 3e:f2:68...
    
    Red->>Blue: ICMP echo request<br/>(ahora sabe la MAC destino)
    Blue->>Red: ICMP echo reply
```

**Capturá el ARP en acción:**
```bash
# Terminal 1: Capturar tráfico en veth-red
sudo ip netns exec ns-red tcpdump -i veth-red -n

# Terminal 2: Limpiar la tabla ARP y hacer ping
sudo ip netns exec ns-red ip neigh flush all
sudo ip netns exec ns-red ping -c 1 10.0.1.2
```

**En tcpdump vas a ver:**
```
ARP, Request who-has 10.0.1.2 tell 10.0.1.1
ARP, Reply 10.0.1.2 is-at 3e:f2:68:27:a1:bb
ICMP echo request, id 1234, seq 1
ICMP echo reply, id 1234, seq 1
```

**Ahora mirá la tabla ARP:**
```bash
sudo ip netns exec ns-red ip neigh show
```

Deberías ver:
```
10.0.1.2 dev veth-red lladdr 3e:f2:68:27:a1:bb REACHABLE
```

- `lladdr`: Link-layer address (dirección MAC)
- `REACHABLE`: El kernel confirmó que esta entrada es válida

**Hacé ping de nuevo sin limpiar el cache:**
```bash
sudo ip netns exec ns-red ping -c 1 10.0.1.2
```

En tcpdump **NO vas a ver el ARP request** esta vez, solo los paquetes ICMP. El kernel ya sabe la MAC y la tiene en cache.

### Experimento 2: Romper la Conectividad (Interfaz DOWN)

¿Qué pasa si bajás una de las interfaces?
```bash
# Bajar veth-red
sudo ip netns exec ns-red ip link set veth-red down

# Intentar ping
sudo ip netns exec ns-red ping -c 1 10.0.1.2
```

**Error esperado:**
```
ping: connect: Network is unreachable
```

**¿Por qué "Network is unreachable" y no "Host unreachable"?**

Mirá la tabla de routing:
```bash
sudo ip netns exec ns-red ip route show
```

Cuando la interfaz está DOWN, la ruta desaparece completamente. El kernel no sabe cómo llegar a la red 10.0.1.0/24, por eso dice "Network unreachable".

**Levantala de nuevo:**
```bash
sudo ip netns exec ns-red ip link set veth-red up
sudo ip netns exec ns-red ping -c 1 10.0.1.2
# Funciona de nuevo
```

### Experimento 3: Ver las Tablas de Routing
```bash
sudo ip netns exec ns-red ip route show
```

**Output esperado:**
```
10.0.1.0/24 dev veth-red proto kernel scope link src 10.0.1.1
```

**Desglose de esta ruta:**

- `10.0.1.0/24`: Red de destino (toda la subnet)
- `dev veth-red`: Interfaz de salida
- `proto kernel`: La ruta fue agregada automáticamente por el kernel
- `scope link`: Esta red está "on-link" (directamente conectada)
- `src 10.0.1.1`: IP de origen a usar cuando enviamos paquetes a esta red

**¿Qué significa "on-link"?** Significa que no necesitás un router/gateway. Los hosts en esta red están directamente conectados al cable (el veth pair en este caso).

Cuando ns-red quiere enviar un paquete a 10.0.1.2:
1. Consulta la tabla de routing
2. Ve que 10.0.1.2 cae en la red 10.0.1.0/24
3. La ruta dice "scope link" → no necesita gateway
4. Usa ARP para descubrir la MAC de 10.0.1.2
5. Envía el paquete directamente por veth-red

### Experimento 4: Cambiar IPs a Subnets Diferentes

¿Qué pasa si ponés las interfaces en subnets diferentes?
```bash
# Cambiar la IP de ns-blue a otra subnet
sudo ip netns exec ns-blue ip addr del 10.0.1.2/24 dev veth-blue
sudo ip netns exec ns-blue ip addr add 192.168.1.2/24 dev veth-blue

# Intentar ping desde ns-red
sudo ip netns exec ns-red ping -c 1 192.168.1.2
```

**Error esperado:**
```
ping: connect: Network is unreachable
```

**¿Por qué?** Mirá la tabla de routing de ns-red:
```bash
sudo ip netns exec ns-red ip route show
```

Solo tiene la ruta para 10.0.1.0/24. No sabe nada sobre 192.168.1.0/24.

**Para arreglarlo, necesitarías agregar una ruta:**
```bash
sudo ip netns exec ns-red ip route add 192.168.1.0/24 dev veth-red
sudo ip netns exec ns-red ping -c 1 192.168.1.2
# Ahora funciona
```

Pero esto es raro en la práctica. Normalmente, dos interfaces conectadas directamente están en la misma subnet. Este experimento muestra por qué: sin la configuración correcta, el kernel no sabe cómo routear.

**Volvé a la configuración original:**
```bash
sudo ip netns exec ns-red ip route del 192.168.1.0/24
sudo ip netns exec ns-blue ip addr del 192.168.1.2/24 dev veth-blue
sudo ip netns exec ns-blue ip addr add 10.0.1.2/24 dev veth-blue
```

### Experimento 5: Capturar Todo el Tráfico

Ejecutá un servidor HTTP simple en ns-blue y conectate desde ns-red para ver tráfico real (no solo ICMP):
```bash
# Terminal 1: Servidor HTTP en ns-blue
sudo ip netns exec ns-blue python3 -m http.server 8000

# Terminal 2: Capturar tráfico
sudo ip netns exec ns-blue tcpdump -i veth-blue -n -A

# Terminal 3: Cliente HTTP desde ns-red
sudo ip netns exec ns-red curl http://10.0.1.2:8000
```

En tcpdump vas a ver:
- El three-way handshake de TCP (SYN, SYN-ACK, ACK)
- La request HTTP GET
- La respuesta HTTP con el HTML
- El cierre de la conexión (FIN, FIN-ACK)

**Esto demuestra que el veth pair puede transportar cualquier protocolo**, no solo ICMP.

## Preguntas de Comprensión

Antes de pasar al próximo lab, asegurate de poder responder estas preguntas:

### 1. ¿Por qué necesitamos permisos de root para crear namespaces?

<details>
<summary>Ver respuesta</summary>

Porque crear namespaces modifica estructuras críticas del kernel que afectan el aislamiento y la seguridad del sistema. Requiere la capability `CAP_SYS_ADMIN`. Sin esta restricción, cualquier usuario podría crear entornos de red aislados y potencialmente bypassear firewalls o políticas de seguridad.

</details>

### 2. ¿Qué pasaría si no levantamos la interfaz loopback en cada namespace?

<details>
<summary>Ver respuesta</summary>

Muchas aplicaciones asumen que `127.0.0.1` (localhost) funciona. Sin la interfaz `lo` activa, no podrías:
- Hacer bind en localhost para servicios
- Conectarte a bases de datos locales que escuchan en 127.0.0.1
- Usar aplicaciones que hacen IPC (Inter-Process Communication) via localhost

El namespace funcionaría para comunicación externa, pero aplicaciones que dependen de localhost fallarían.

</details>

### 3. ¿Por qué las interfaces comienzan en estado DOWN?

<details>
<summary>Ver respuesta</summary>

Por control y seguridad:
1. Permite configurar IPs, rutas, y firewall antes de que fluya tráfico
2. Previene que se pierdan paquetes durante la configuración
3. Evita que una interfaz mal configurada genere tráfico inválido
4. Da al administrador control explícito sobre cuándo activar la interfaz

</details>

### 4. ¿Cuál es la diferencia entre un veth pair y una interfaz física como eth0?

<details>
<summary>Ver respuesta</summary>

- **Interfaz física (eth0)**: Conectada a hardware real (NIC). Los paquetes salen al cable físico.
- **Veth pair**: Completamente virtual, existe solo en memoria del kernel. Los paquetes nunca salen de la máquina.

Sin embargo, desde el punto de vista de las aplicaciones, son idénticas. Ambas son interfaces de red estándar que soportan los mismos protocolos (TCP, UDP, ICMP, etc.).

</details>

### 5. ¿Qué protocolo se usa para mapear IPs a direcciones MAC, y cuándo se usa?

<details>
<summary>Ver respuesta</summary>

**ARP (Address Resolution Protocol)**.

Se usa cuando:
- El kernel necesita enviar un paquete a una IP en la misma subnet
- No tiene la MAC address en su cache
- Envía un broadcast ARP preguntando "¿Quién tiene esta IP?"
- El dueño de esa IP responde con su MAC
- El kernel guarda esta info en su ARP cache por unos minutos

Para IPs fuera de la subnet, el paquete se envía al gateway, así que el kernel hace ARP para la MAC del gateway, no la del destino final.

</details>

## Troubleshooting Común

### "Cannot find device veth-red"

**Causa**: Ya moviste la interfaz a un namespace, y ahora estás tratando de moverla de nuevo.

**Solución**: Las interfaces solo existen en un namespace a la vez. Para resetear, borrá y recreá:
```bash
sudo ip netns del ns-red
sudo ip netns del ns-blue
./setup.sh
```

### "Network is unreachable"

**Causa**: La interfaz está DOWN o la ruta no existe.

**Diagnóstico**:
```bash
sudo ip netns exec ns-red ip link show veth-red  # ¿Está UP?
sudo ip netns exec ns-red ip route show           # ¿Existe la ruta?
```

### Ping funciona pero otras aplicaciones no

**Causa**: Posiblemente problemas de MTU o firewall.

**Diagnóstico**:
```bash
# Ver MTU
sudo ip netns exec ns-red ip link show veth-red | grep mtu

# Ver reglas de firewall
sudo ip netns exec ns-red iptables -L -v -n
```

## Limpieza

Cuando termines con el lab:
```bash
sudo ./cleanup.sh
```

Esto borra los namespaces. Cuando borrás un namespace, todas las interfaces dentro de él se borran automáticamente, incluyendo su extremo del veth pair.

## Próximo Lab

En el [Lab 02: Bridge Network](../02-bridge-network/), vamos a conectar **tres** namespaces usando un bridge (switch virtual), aprendiendo cómo funciona el MAC learning y el forwarding de Layer 2.

## Referencias

- [ip-netns man page](https://man7.org/linux/man-pages/man8/ip-netns.8.html)
- [Linux Network Namespaces](https://www.kernel.org/doc/html/latest/networking/netns.html)
- [Virtual Ethernet Device](https://man7.org/linux/man-pages/man4/veth.4.html)
