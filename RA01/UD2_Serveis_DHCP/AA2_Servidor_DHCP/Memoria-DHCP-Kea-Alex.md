# Activitat guiada de DHCP amb Kea i Zorin

> **MP 0227 · Serveis de xarxa · 2n SMX · RA1**
> Alumne: **Alex** · Número de llista: **X = 1** · Data: 30/11/2026

## Resum

He configurat un servidor **DHCPv4 amb Kea 3.0.3** a Ubuntu Server 26.04.1 i un client **Zorin OS 18.1** a la mateixa xarxa interna de VirtualBox (`SMX-LAB`). He comprovat que el client rep una IP del pool i les opcions previstes. He capturat la negociació DORA amb Wireshark i n'he classificat cada missatge com a broadcast o unicast. Finalment he creat una reserva per MAC a `192.168.1.55` i he comprovat que funciona i que es manté després de reiniciar.

Totes les captures i sortides d'aquest document són de les meves VM.

---

## 1. Identificació i versions

| Element | Valor |
|---|---|
| Hipervisor | Oracle VirtualBox (amfitrió Windows) |
| Servidor | Ubuntu Server 26.04.1 LTS, hostname `ubuntu-kea` |
| Servei DHCP | ISC Kea DHCPv4 **3.0.3** (`kea-dhcp4 -v`) |
| Client | Zorin OS 18.1, hostname `alex-VirtualBox` |
| Analitzador | Wireshark 4.2.2 |

## 2. Topologia

| Màquina | Adaptador | Mode VirtualBox | Interfície | MAC | IP |
|---|---|---|---|---|---|
| UbuntuServer_KEA | 1 | NAT | `enp0s3` | `08:00:27:a0:f5:31` | `10.0.2.15/24` (DHCP de VirtualBox) |
| UbuntuServer_KEA | 2 | Xarxa interna `SMX-LAB` | `enp0s8` | `08:00:27:a4:73:72` | `192.168.1.1/24` (estàtica) |
| ZORIN | 1 | Xarxa interna `SMX-LAB` | `enp0s3` | `08:00:27:30:b7:e5` | Automàtica (Kea) |

El NAT de Zorin s'ha fet servir només per instal·lar Wireshark. Després l'he canviat a `SMX-LAB`, perquè el DHCP de VirtualBox no amagui el resultat de la prova.

![Adaptador 1 del servidor en NAT](Imatges/01-adaptador-1-del-servidor-en-nat.jpg)
![Adaptador 2 del servidor a SMX-LAB](Imatges/02-adaptador-2-del-servidor-a-smx-lab.jpg)
![Interfícies detectades per l'instal·lador](Imatges/03-interficies-detectades-per-l-installador.jpg)
![Adaptador de Zorin a SMX-LAB](Imatges/04-adaptador-de-zorin-a-smx-lab.jpg)

## 3. Pla d'adreçament

| Dada | Valor |
|---|---|
| Número de llista | 1 |
| Xarxa interna | `SMX-LAB` |
| Subxarxa | `192.168.1.0/24` |
| IP del servidor | `192.168.1.1/24` |
| Pool | `192.168.1.10` – `192.168.1.50` |
| Passarel·la anunciada | `192.168.1.254` |
| DNS anunciat | `8.8.8.8` |
| Reserva | `192.168.1.55` |
| Broadcast | `192.168.1.255` |
| Temporitzadors | valid-lifetime 4000 s, T1 1000 s, T2 2000 s |

**Càlculs:**

- `/24` → `32 − 24 = 8` bits de host → `2^8 = 256` adreces, `254` assignables (sense `.0` de xarxa ni `.255` de broadcast).
- Pool: `50 − 10 + 1 = 41` adreces.
- `.1`, `.55` i `.254` són dins de la subxarxa però fora del pool.

**Per què `.55` no és fora de la subxarxa:** la subxarxa és tot el rang `192.168.1.0–255`. El pool és només el tros que Kea reparteix dinàmicament. La reserva `.55` pertany a la mateixa xarxa `/24`, però queda fora del pool perquè cap altre client la rebi de manera dinàmica.

**Adaptació respecte del PDF:** el PDF fa servir `192.169.X.0`, que **no** és un rang privat RFC 1918. Per això faig servir `192.168.1.0/24` a tota la pràctica (Netplan, Kea, client i memòria).

> En aquesta topologia no hi ha cap router a `.254`. El client rep aquesta opció correctament, però no té Internet. És el comportament esperat: no s'ha configurat cap encaminament ni NAT dins d'Ubuntu.

---

## 4. Xarxa del servidor (Netplan)

Estat inicial: només `enp0s3` tenia IP. El fitxer real era `/etc/netplan/00-installer-config.yaml`. Abans d'editar-lo n'he fet còpia: `sudo cp -a /etc/netplan /root/netplan-abans-kea`.

![Estat inicial del servidor](Imatges/05-estat-inicial-del-servidor.jpg)

```bash
alex@ubuntu-kea:~$ sudo cat /etc/netplan/00-installer-config.yaml
network:
  version: 2
  renderer: networkd
  ethernets:
    enp0s3:
      dhcp4: true
    enp0s8:
      dhcp4: false
      addresses:
        - 192.168.1.1/24
alex@ubuntu-kea:~$ sudo netplan generate
alex@ubuntu-kea:~$ sudo netplan try        # confirmat amb ENTER
alex@ubuntu-kea:~$ ip -4 -br addr
lo               UNKNOWN        127.0.0.1/8
enp0s3           UP             10.0.2.15/24 metric 100
enp0s8           UP             192.168.1.1/24
alex@ubuntu-kea:~$ ip route
default via 10.0.2.2 dev enp0s3 proto dhcp src 10.0.2.15 metric 100
10.0.2.0/24 dev enp0s3 proto kernel scope link src 10.0.2.15 metric 100
...
192.168.1.0/24 dev enp0s8 proto kernel scope link src 192.168.1.1
alex@ubuntu-kea:~$ getent hosts ubuntu.com
2620:2d:4000:1::26 ubuntu.com
...
```

**Conclusió:** NAT i xarxa interna queden separats. La interna té `.1/24` sense gateway ni DNS, perquè aquests valors s'anuncien als clients des de Kea. La ruta per defecte i la resolució de noms del servidor continuen anant per NAT.

![Netplan i comprovacions](Imatges/06-netplan-i-comprovacions.jpg)

## 5. Instal·lació de Kea i selecció de serveis

```bash
alex@ubuntu-kea:~$ sudo apt install -y kea      # a l'assistent: configured_random_password
alex@ubuntu-kea:~$ kea-dhcp4 -v
3.0.3
alex@ubuntu-kea:~$ sudo systemctl stop kea-dhcp4-server
alex@ubuntu-kea:~$ sudo systemctl disable --now kea-dhcp6-server
alex@ubuntu-kea:~$ sudo systemctl disable --now kea-dhcp-ddns-server
alex@ubuntu-kea:~$ sudo systemctl disable --now kea-ctrl-agent
alex@ubuntu-kea:~$ systemctl is-active kea-dhcp6-server kea-dhcp-ddns-server kea-ctrl-agent
inactive
inactive
inactive
alex@ubuntu-kea:~$ systemctl is-enabled kea-dhcp6-server kea-dhcp-ddns-server kea-ctrl-agent
disabled
disabled
disabled
```

![Versió de Kea i primera incidència](Imatges/07-versio-de-kea-i-primera-incidencia.jpg)
![DHCPv6, DDNS i ctrl-agent aturats i deshabilitats](Imatges/08-dhcpv6-ddns-i-ctrl-agent-aturats-i-desha.jpg)

## 6. Configuració DHCPv4

Còpia prèvia: `sudo cp -a /etc/kea/kea-dhcp4.conf /etc/kea/kea-dhcp4.conf.abans-activitat`. El fitxer complet és a [`configuracions/kea-dhcp4-dinamic.conf`](configuracions/kea-dhcp4-dinamic.conf):

```json
{
  "Dhcp4": {
    "interfaces-config": {
      "interfaces": ["enp0s8"]
    },
    "valid-lifetime": 4000,
    "renew-timer": 1000,
    "rebind-timer": 2000,
    "lease-database": {
      "type": "memfile",
      "persist": true,
      "name": "/var/lib/kea/kea-leases4.csv"
    },
    "subnet4": [
      {
        "id": 1,
        "subnet": "192.168.1.0/24",
        "pools": [
          { "pool": "192.168.1.10 - 192.168.1.50" }
        ],
        "option-data": [
          { "name": "routers", "data": "192.168.1.254" },
          { "name": "domain-name-servers", "data": "8.8.8.8" }
        ]
      }
    ]
  }
}
```

Revisió: Kea escolta només `enp0s8` (no NAT ni `*`), la subxarxa acaba en `.0/24`, el pool va de `.10` a `.50` (`.1` en queda fora), `routers` és `.254` i el DNS és `8.8.8.8`. L'adreça `.1` del servidor no apareix ni al pool ni com a gateway: ja està configurada a Netplan, i Kea tria la subxarxa que correspon a la seva interfície.

![Fitxer de configuració de Kea](Imatges/09-fitxer-de-configuracio-de-kea.jpg)

## 7. Validació i servei

```bash
alex@ubuntu-kea:~$ sudo -u _kea kea-dhcp4 -t /etc/kea/kea-dhcp4.conf
... DHCPSRV_CFGMGR_NEW_SUBNET4 a new subnet has been added to configuration: 192.168.1.0/24
    with params: t1=1000, t2=2000, valid-lifetime=4000
... DHCPSRV_CFGMGR_ADD_IFACE listening on interface enp0s8
alex@ubuntu-kea:~$ sudo systemctl restart kea-dhcp4-server
alex@ubuntu-kea:~$ sudo systemctl enable kea-dhcp4-server
alex@ubuntu-kea:~$ systemctl status kea-dhcp4-server --no-pager
● kea-dhcp4-server.service - Kea IPv4 DHCP daemon
     Loaded: loaded (...; enabled; preset: enabled)
     Active: active (running) since Mon 2026-11-30 11:29:28 UTC
...  DHCP4_STARTED Kea DHCPv4 server version 3.0.3 started
alex@ubuntu-kea:~$ systemctl is-enabled kea-dhcp4-server
enabled
```

La validació no mostra errors: només dos avisos (`WARN`) informatius sobre multithreading.

> La validació s'executa com a usuari `_kea` i no com a root. Ho explico a la incidència 2.

![Validació correcta](Imatges/10-validacio-correcta.jpg)
![Servei actiu i habilitat](Imatges/11-servei-actiu-i-habilitat.jpg)

---

## 8. Preparació del client

A Zorin, amb NAT temporal, he instal·lat Wireshark i he respost **Sí** a la pregunta de captura per a usuaris no root. Després he afegit el meu usuari al grup:

```bash
alex@alex-VirtualBox:~$ sudo apt install -y wireshark
alex@alex-VirtualBox:~$ sudo usermod -aG wireshark alex
alex@alex-VirtualBox:~$ ip -br link
enp0s3           UP             08:00:27:30:b7:e5 <BROADCAST,MULTICAST,UP,LOWER_UP>
alex@alex-VirtualBox:~$ nmcli connection show
NAME                UUID                                  TYPE      DEVICE
Wired connection 1  31cf69b1-d8be-3a6c-bb0a-ca0fd7b0fd93  ethernet  enp0s3
```

![Interfície i perfils de Zorin](Imatges/12-interficie-i-perfils-de-zorin.jpg)
![Versió de Wireshark](Imatges/13-versio-de-wireshark.jpg)

He desactivat l'autoconnexió del perfil antic i n'he creat un de nou en IPv4 automàtic, sense autoconnexió, per controlar el moment exacte de la petició DHCP:

```bash
alex@alex-VirtualBox:~$ sudo nmcli connection modify 31cf69b1-d8be-3a6c-bb0a-ca0fd7b0fd93 connection.autoconnect no
alex@alex-VirtualBox:~$ sudo nmcli connection add type ethernet ifname enp0s3 con-name Kea-LAB ipv4.method auto connection.autoconnect no
Connection 'Kea-LAB' (9fdfcc69-…) successfully added.
```

![Perfil Kea-LAB](Imatges/14-perfil-kea-lab.jpg)

Després de passar l'adaptador a `SMX-LAB` i tornar a arrencar:

```bash
alex@alex-VirtualBox:~$ id -nG
alex adm cdrom sudo dip plugdev users lpadmin sambashare wireshark
alex@alex-VirtualBox:~$ dumpcap -D
1. enp0s3
2. any
3. lo (Loopback)
...
alex@alex-VirtualBox:~$ nmcli device status
DEVICE  TYPE      STATE         CONNECTION
enp0s3  ethernet  disconnected  --
```

**Conclusió:** l'usuari pot capturar sense `sudo` i el client està desconnectat i a punt per fer una petició DHCP nova.

![Zorin preparat per capturar](Imatges/15-zorin-preparat-per-capturar.jpg)

## 9. Captura i interpretació de la negociació

He iniciat la captura a la interfície concreta **abans** d'activar el perfil:

```bash
alex@alex-VirtualBox:~$ wireshark -i enp0s3 -k -a duration:60 -w 01-dhcp-dinamic.pcapng
# en una segona terminal:
alex@alex-VirtualBox:~$ nmcli connection up Kea-LAB
Connection successfully activated (D-Bus active path: /org/freedesktop/NetworkManager/ActiveConnection/2)
```

La captura té 77 paquets. Amb el filtre de visualització `dhcp` en queden 4: un **DORA complet**, tots amb el mateix **Transaction ID `0xbc83819e`**.

![DORA a Wireshark](Imatges/16-dora-a-wireshark.jpg)

### Taula d'adreces observades

| Paquet | Missatge | IP origen → destí | IPv4 | MAC origen → destí | Ethernet | UDP |
|---|---|---|---|---|---|---|
| 1 | Discover | `0.0.0.0` → `255.255.255.255` | Broadcast limitat | `08:00:27:30:b7:e5` → `ff:ff:ff:ff:ff:ff` | Broadcast | 68 → 67 |
| 2 | Offer | `192.168.1.1` → `192.168.1.10` | Unicast | `08:00:27:a4:73:72` → `08:00:27:30:b7:e5` | Unicast | 67 → 68 |
| 3 | Request | `0.0.0.0` → `255.255.255.255` | Broadcast limitat | `08:00:27:30:b7:e5` → `ff:ff:ff:ff:ff:ff` | Broadcast | 68 → 67 |
| 5 | ACK | `192.168.1.1` → `192.168.1.10` | Unicast | `08:00:27:a4:73:72` → `08:00:27:30:b7:e5` | Unicast | 67 → 68 |

**Justificació:**

- **Discover i Request** són broadcast a les dues capes. El client encara no té IP (origen `0.0.0.0`) i no sap quin servidor hi ha, així que envia a `255.255.255.255` i a `ff:ff:ff:ff:ff:ff`. L'origen `0.0.0.0` no fa que el paquet sigui broadcast: el que ho determina és la destinació.
- **Offer i ACK** són unicast a les dues capes. El client no ha activat el bit *Broadcast* (`Bootp flags: 0x0000 (Unicast)`), de manera que Kea respon directament a la MAC del client (`08:00:27:30:b7:e5`) i a la IP que li ofereix (`192.168.1.10`). Altres clients o configuracions podrien rebre aquestes respostes en broadcast. Aquí escric el que mostra la meva captura.
- La MAC del client apareix dues vegades: a la capçalera Ethernet i al camp *Client MAC address* de DHCP. No són el mateix camp: en un Discover, la trama va a `ff:ff…` però dins del missatge hi ha la MAC del client.

![Detall de l'Offer: MAC i IP unicast](Imatges/17-detall-de-l-offer-mac-i-ip-unicast.jpg)
![Request en broadcast](Imatges/18-request-en-broadcast.jpg)
![ACK en unicast](Imatges/19-ack-en-unicast.jpg)

## 10. Comprovació del client

Opcions de l'ACK (paquet 5): màscara `255.255.255.0`, **Router `192.168.1.254`**, **DNS `8.8.8.8`**, lease time 1 h 6 min 40 s (**4000 s**), **Server Identifier `192.168.1.1`**, T1 16 min 40 s (1000 s), T2 33 min 20 s (2000 s).

![Opcions de l'ACK](Imatges/20-opcions-de-l-ack.jpg)

```bash
alex@alex-VirtualBox:~$ ip -4 -br addr
enp0s3           UP             192.168.1.10/24
alex@alex-VirtualBox:~$ ip route
default via 192.168.1.254 dev enp0s3 proto dhcp src 192.168.1.10 metric 20100
192.168.1.0/24 dev enp0s3 proto kernel scope link src 192.168.1.10 metric 100
alex@alex-VirtualBox:~$ nmcli -f GENERAL.DEVICE,GENERAL.HWADDR,GENERAL.CONNECTION,IP4 device show enp0s3
GENERAL.HWADDR:      08:00:27:30:B7:E5
GENERAL.CONNECTION:  Kea-LAB
IP4.ADDRESS[1]:      192.168.1.10/24
IP4.GATEWAY:         192.168.1.254
IP4.DNS[1]:          8.8.8.8
alex@alex-VirtualBox:~$ resolvectl dns enp0s3
Link 2 (enp0s3): 8.8.8.8
alex@alex-VirtualBox:~$ ping -c 4 192.168.1.1
4 packets transmitted, 4 received, 0% packet loss, time 3083ms
```

| Dada | Esperat | Observat | Conclusió |
|---|---|---|---|
| IP | `.10–.50` | `192.168.1.10` | Correcte, dins del pool |
| Prefix | `/24` | `/24` | Correcte |
| Passarel·la | `192.168.1.254` | `192.168.1.254` | Correcte |
| DNS | `8.8.8.8` | `8.8.8.8` | Correcte |
| Servidor DHCP | `192.168.1.1` | `192.168.1.1` (Server Identifier) | És Kea, no el NAT `10.0.2.2` |
| Concessió | 4000 s | 4000 s a l'ACK | Correcte |

![IP, ruta i ping](Imatges/21-ip-ruta-i-ping.jpg)
![nmcli del client](Imatges/22-nmcli-del-client.jpg)
![DNS del client](Imatges/23-dns-del-client.jpg)

**Internet:** el client rep correctament la ruta cap a `.254`, però no navega perquè aquest router no existeix. Les opcions DHCP són correctes: el que falta és l'encaminament, que no forma part de l'activitat. No he canviat el gateway a `.1`.

---

## 11. Concessions al servidor

```bash
alex@ubuntu-kea:~$ sudo cat /var/lib/kea/kea-leases4.csv
address,hwaddr,client_id,valid_lifetime,expire,subnet_id,fqdn_fwd,fqdn_rev,hostname,state,user_context,pool_id
192.168.1.10,08:00:27:30:b7:e5,01:08:00:27:30:b7:e5,4000,1796043028,1,0,0,alex-virtualbox,0,,0
```

| Camp | Valor | Interpretació |
|---|---|---|
| address | `192.168.1.10` | La mateixa IP que l'ACK i que `ip addr` del client |
| hwaddr | `08:00:27:30:b7:e5` | MAC de la interfície interna de Zorin |
| client_id | `01:08:00:27:30:b7:e5` | Tipus 01 (Ethernet) + MAC, igual que l'opció 61 de la captura |
| valid_lifetime | `4000` | Coincideix amb el lease time de l'ACK |
| expire | `1796043028` | Temps Unix → 30/11/2026 12:50:28 UTC (concessió + 4000 s) |
| subnet_id | `1` | La subxarxa `192.168.1.0/24` del JSON |
| hostname | `alex-virtualbox` | Opció 12 enviada pel client |
| state | `0` | Concessió vigent (default) |

![Concessió al CSV](Imatges/24-concessio-al-csv.jpg)

## 12. Reserva `.55`

He fet una còpia de la configuració dinàmica (`/etc/kea/kea-dhcp4.conf.dinamic-validat`). Després he afegit `reservations` **dins de la subxarxa**, al mateix nivell que `pools`, amb la MAC real del client. El fitxer complet és a [`configuracions/kea-dhcp4-reserva.conf`](configuracions/kea-dhcp4-reserva.conf):

```json
        "option-data": [
          { "name": "routers", "data": "192.168.1.254" },
          { "name": "domain-name-servers", "data": "8.8.8.8" }
        ],
        "reservations": [
          {
            "hw-address": "08:00:27:30:b7:e5",
            "ip-address": "192.168.1.55"
          }
        ]
```

Validació (`sudo -u _kea kea-dhcp4 -t ...`) sense errors, i després `sudo systemctl restart kea-dhcp4-server`: **active (running)**.

![Reserva configurada i validada](Imatges/25-reserva-configurada-i-validada.jpg)
![Kea reiniciat](Imatges/26-kea-reiniciat.jpg)

Nova captura (`02-dhcp-reserva.pcapng`) mentre reconnectava el perfil, que continua en **automàtic**:

```bash
alex@alex-VirtualBox:~$ nmcli connection down Kea-LAB
alex@alex-VirtualBox:~$ nmcli connection up Kea-LAB
alex@alex-VirtualBox:~$ ip -4 -br addr
enp0s3           UP             192.168.1.55/24
alex@alex-VirtualBox:~$ ip route
default via 192.168.1.254 dev enp0s3 proto dhcp src 192.168.1.55 metric 20100
```

![Client amb .55](Imatges/27-client-amb-55.jpg)

Seqüència observada amb el filtre `dhcp`:

| Paquet | Missatge | IP origen → destí | Explicació |
|---|---|---|---|
| 27 | Request | `0.0.0.0` → `255.255.255.255` | El client demana la concessió recordada (`.10`) |
| 28 | **NAK** | `192.168.1.1` → `255.255.255.255` | Kea la rebutja perquè ara aquest client té reservada la `.55` |
| 29 | Discover | `0.0.0.0` → `255.255.255.255` | El client torna a començar |
| 30 | Offer | `192.168.1.1` → `192.168.1.55` | Kea ofereix la IP reservada |
| 31 | Request | `0.0.0.0` → `255.255.255.255` | El client l'accepta |
| 33 | ACK | `192.168.1.1` → `192.168.1.55` | Confirmació de la `.55` |

![Captura de la reserva amb NAK i DORA](Imatges/28-captura-de-la-reserva-amb-nak-i-dora.jpg)

Al servidor, el CSV acumula files: **no són quatre clients**, són actualitzacions de l'únic client.

```text
192.168.1.10,08:00:27:30:b7:e5,...,4000,1796043028,...   ← concessió inicial
192.168.1.10,08:00:27:30:b7:e5,...,4000,1796044029,...   ← renovació en reconnectar
192.168.1.55,08:00:27:30:b7:e5,...,4000,1796044153,...   ← concessió de la reserva
192.168.1.10,08:00:27:30:b7:e5,...,0,1796040029,...      ← la .10 queda alliberada (valid_lifetime 0)
```

![Concessions després de la reserva](Imatges/29-concessions-despres-de-la-reserva.jpg)

## 13. Persistència

He reiniciat Ubuntu Server (`sudo reboot`) i ho he comprovat:

```bash
alex@ubuntu-kea:~$ ip -4 -br addr
enp0s3           UP             10.0.2.15/24 metric 100
enp0s8           UP             192.168.1.1/24
alex@ubuntu-kea:~$ systemctl is-active kea-dhcp4-server
active
alex@ubuntu-kea:~$ systemctl is-enabled kea-dhcp4-server
enabled
alex@ubuntu-kea:~$ systemctl is-enabled kea-dhcp6-server kea-dhcp-ddns-server kea-ctrl-agent
disabled
disabled
disabled
```

Al client, després de reconnectar, torna a rebre `192.168.1.55/24` i fa `ping 192.168.1.1` amb 3/3 respostes.

![Persistència al servidor](Imatges/30-persistencia-al-servidor.jpg)
![Persistència al client](Imatges/31-persistencia-al-client.jpg)

---

## 14. Incidències

| # | Símptoma | Hipòtesi | Prova | Canvi | Comprovació final |
|---|---|---|---|---|---|
| 1 | `kea-dhcp-ddns-server` i `kea-ctrl-agent` continuaven *enabled/active* | Les ordres s'havien escrit abans que acabés l'anterior, i un text va anar a parar a la petició de contrasenya de polkit | A la pantalla hi havia `AUTHENTICATION FAILED` i `Permission denied` | Repetir les dues ordres, d'una en una i esperant que acabi cadascuna | Totes tres unitats `inactive` i `disabled` ([04a](Imatges/07-versio-de-kea-i-primera-incidencia.jpg), [04b](Imatges/08-dhcpv6-ddns-i-ctrl-agent-aturats-i-desha.jpg)) |
| 2 | `sudo kea-dhcp4 -t` → `Unable to open file /etc/kea/kea-dhcp4.conf` | Permisos o AppArmor | `ls -la /etc/kea` com a usuari → *Permission denied*. Al kernel: `apparmor="DENIED" ... profile="kea-dhcp4" capname="dac_override"` | `/etc/kea` és `_kea:_kea 750`, i el perfil AppArmor de Kea 3 no deixa que root se salti els permisos. Valido com a `_kea`: `sudo -u _kea kea-dhcp4 -t ...` | Validació correcta i servei actiu (05b, [06a](Imatges/10-validacio-correcta.jpg)) |
| 3 | Pantalla negra a Zorin en desbloquejar la sessió | La VM ja s'havia d'arrencar amb `nomodeset` (no té controlador gràfic) i el bloqueig de pantalla no es recuperava | Teclat i ratolí no responien | Reiniciar la VM i desactivar el bloqueig (`gsettings ... lock-enabled false`, `idle-delay 0`) | Escriptori estable durant tota la pràctica |
| 4 | El client manté la `.10` en reconnectar després de crear la reserva | El client recorda la concessió anterior | A la captura: Request de la `.10` → NAK | Cap: és el comportament correcte de DHCP | Discover/Offer/Request/ACK amb la `.55` ([21](Imatges/28-captura-de-la-reserva-amb-nak-i-dora.jpg)) |

## 15. Conclusions

- Kea DHCPv4 escolta **només** la interfície interna i reparteix adreces del pool `.10–.50` amb les opcions demanades (gateway `.254`, DNS `8.8.8.8`, 4000/1000/2000 s).
- La captura mostra un **DORA complet**. Discover i Request són broadcast a les capes 2 i 3, i Offer i ACK unicast (el client no ha demanat broadcast).
- El registre del CSV es correspon amb l'ACK i amb la IP i la MAC del client.
- La **reserva per MAC** funciona amb el client en automàtic: el NAK de l'antiga `.10` és la prova que Kea aplica la reserva.
- La configuració és **persistent** després de reiniciar el servidor.
- **No s'ha desplegat:** cap router a `.254` ni sortida a Internet per al client. DHCP anuncia la passarel·la, però l'encaminament no forma part d'aquesta activitat.

## Fitxers lliurats

| Fitxer | Contingut |
|---|---|
| `README.md` | Aquesta memòria |
| `configuracions/netplan.yaml` | Netplan del servidor |
| `configuracions/kea-dhcp4-dinamic.conf` | Configuració validada abans de la reserva |
| `configuracions/kea-dhcp4-reserva.conf` | Configuració final amb la MAC real |
| `captures/01-dhcp-dinamic.pcapng` | Negociació dinàmica (DORA) — copiat des de `~/` de Zorin |
| `captures/02-dhcp-reserva.pcapng` | NAK + DORA en aplicar la reserva |
| `imatges/` | Captures de pantalla comentades |

No s'inclouen contrasenyes ni el fitxer `kea-api-password`.
