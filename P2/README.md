# BADASS — Partie 2 : Discovering a VXLAN

## 0. Rendu

```
P2/
├── static/     router-1.sh  router-2.sh  host-1.sh  host-2.sh
├── multicast/  router-1.sh  router-2.sh  host-1.sh  host-2.sh
└── P2.gns3project   (export ZIP, Include base images)
```
Les conteneurs perdent leur config au redémarrage : en soutenance, on **colle les scripts** dans chaque console.

---

## 1. Topologie et fonctionnement attendu

```
host-1 ─eth0──eth1─ router-1 ─eth0── switch ──eth0─ router-2 ─eth1──eth0─ host-2
30.1.1.1/24       [br0+vxlan10]  10.1.1.1/24    10.1.1.2/24 [br0+vxlan10]       30.1.1.2/24
```

**But :** deux hôtes du **même sous-réseau** (`30.1.1.0/24`) mais **séparés par des routeurs** doivent se parler comme s'ils étaient **sur le même switch**.

Être sur le même réseau local demande la même plage d'IP (✓) **et** d'être reliés en L2 (✗). Or les trames Ethernet et les broadcasts ARP **ne traversent pas un routeur** → on utilise **VXLAN**.

- **Underlay** = réseau réel entre les routeurs : `10.1.1.0/24` (seules IP des routeurs, sur `eth0`).
- **Overlay** = réseau virtuel des hôtes : `30.1.1.0/24`. Les routeurs n'y ont **pas d'IP** : pour les hôtes, ils sont un switch.
- Les hôtes n'ont **ni passerelle ni route** : l'autre hôte est vu comme local.
- **VNI = 10** (interface `vxlan10`).

**Trajet d'un ping :**
```
host-1 → eth1 → br0 → vxlan10 → eth0 ══ switch ══ eth0 → vxlan10 → br0 → eth1 → host-2
              router-1 : emballe                    router-2 : déballe
```
1. `br0` fait passer la trame de host-1, intacte, d'`eth1` à `vxlan10`.
2. `vxlan10` l'emballe dans un paquet UDP/IP `10.1.1.1 → 10.1.1.2`.
3. La table de routage (`10.1.1.0/24 dev eth0`, ajoutée automatiquement par `ip addr add`) le fait sortir par `eth0`.
4. Sur router-2 : paquet UDP port 4789 → donné à `vxlan10` → déballé → `br0` → `eth1` → host-2 reçoit la trame d'origine.

Preuve : le ping affiche **`ttl=64`** → aucun routeur traversé du point de vue des hôtes.

---

## 2. Théorie (questions de la correction)

### 2.1 Qu'est-ce que VXLAN ?

**VXLAN (Virtual eXtensible LAN, RFC 7348) crée des réseaux locaux virtuels (L2) par-dessus un réseau routé (L3), en encapsulant les trames Ethernet dans des paquets UDP/IP.**

- **VTEP** (*VXLAN Tunnel End Point*) : équipement à chaque bout du tunnel, qui emballe/déballe. Ici les routeurs ; concrètement l'interface `vxlan10`.
- **VNI** (*VXLAN Network Identifier*) : numéro du réseau virtuel (10). Identique sur tous les VTEP d'un réseau virtuel, différent pour des réseaux séparés.

**Encapsulation :**
```
[ Ethernet ext. : MAC router-1 → MAC router-2 ]   ┐
[ IP ext. : 10.1.1.1 → 10.1.1.2 ]                 │ underlay (+ ~50 octets)
[ UDP dst 4789 ][ VXLAN VNI 10 ]                  ┘
   [ Ethernet int. : MAC host-1 → MAC host-2 ]    ┐ overlay : la trame
   [ IP int. : 30.1.1.1 → 30.1.1.2 ][ ICMP ]      ┘ d'origine, intacte
```
- IP + UDP extérieurs : pour traverser un réseau routé de VTEP à VTEP. 4789 = port réservé à VXLAN ; UDP car léger (la fiabilité est gérée à l'intérieur).
- Trame extérieure : tout paquet voyage dans une trame sur un câble.
- Surcoût ~50 octets → **MTU de `vxlan10` = 1450** (1500 − 50).

**Intérêt :** déplacer une VM sans changer son IP, relier des conteneurs sur des machines différentes (Kubernetes/Flannel), isoler les clients d'un datacenter (un VNI par client).

### 2.2 Différences VXLAN / VLAN

Un **VLAN** (norme 802.1Q) découpe **un même réseau L2** (mêmes switchs) en plusieurs réseaux isolés, en ajoutant une étiquette (**tag**) de 4 octets dans la trame Ethernet.

| | **VLAN** | **VXLAN** |
|---|---|---|
| Principe | étiquette (tag) dans la trame | trame entière encapsulée dans UDP/IP |
| Identifiant | VLAN ID sur 12 bits → **4094** réseaux | VNI sur 24 bits → **~16 millions** |
| Portée | limité à **un même réseau L2** (switchs reliés) | traverse **un réseau routé L3** (datacenters, sites distants) |
| Surcoût | 4 octets | ~50 octets |
| Usage | entreprise, campus | datacenters, cloud |

En résumé : le VLAN **découpe** un réseau local ; VXLAN **étend** un réseau local à travers un réseau routé, à très grande échelle.

### 2.3 Le switch du sujet

Le switch GNS3 (Ethernet switch) relie `eth0` de router-1 et `eth0` de router-2 : il forme l'**underlay** `10.1.1.0/24` et transporte les paquets VXLAN d'un routeur à l'autre.

Un **switch** (L2) :
- relie les machines d'un **même réseau local** ;
- transmet les trames d'après les **adresses MAC**, jamais les IP ;
- apprend sur quel port se trouve chaque MAC (table MAC) ;
- envoie un broadcast sur tous ses ports sauf celui d'arrivée ;
- ne donne pas d'IP (rôle d'un serveur DHCP).

### 2.4 Le bridge du sujet

Le **bridge `br0`** est un **switch virtuel à l'intérieur de Linux**, présent sur chaque routeur. Il relie `eth1` (vers l'hôte) et `vxlan10` (vers le tunnel).

- Par défaut, deux interfaces Linux sont indépendantes. En **routage**, une trame ne passe jamais d'une interface à l'autre : le routeur l'ouvre, lit l'IP et en refait une nouvelle (L3).
- Le bridge, lui, fait passer **la même trame intacte** d'une interface à l'autre, d'après les MAC (L2). C'est ce qu'il faut pour VXLAN.
- Les interfaces branchées dans un bridge sont des **ports de switch** → pas d'IP.
- Les deux `br0` reliés par le tunnel donnent l'illusion d'**un seul switch**.

`br0` = le switch virtuel qui relie ; `vxlan10` = le port de ce switch qui mène, à travers le tunnel, au switch de l'autre routeur.

### 2.5 Broadcast / multicast

| | Destinataire | Exemple | Portée |
|---|---|---|---|
| **Unicast** | une machine | `10.1.1.2` | |
| **Broadcast** | **toutes** les machines du réseau local | `10.1.1.255`, MAC `ff:ff:ff:ff:ff:ff` | réseau local uniquement, ne traverse pas les routeurs |
| **Multicast** | les machines **abonnées à un groupe** | `239.1.1.1` (plage `224.0.0.0`–`239.255.255.255`) | seuls les abonnés reçoivent |

Exemple de broadcast : **ARP** (« qui a l'IP 30.1.1.2 ? »), auquel seule la machine concernée répond avec sa MAC. Réponse gardée dans le cache ARP (`ip neigh`).

Dans la partie 2, le **multicast** sert à transporter les broadcasts de l'overlay vers **tous les VTEP** sans avoir à les lister.

---

## 3. Pratique — mode statique

### Principe
Chaque VTEP connaît **l'IP de l'autre VTEP**, écrite à la main (`remote`). Tous les envois entre VTEP sont en **unicast**.

### `static/router-1.sh`
```sh
#!/bin/sh
# router-mvachera-1 : VTEP de gauche - VXLAN statique (VNI 10)

# Underlay : IP sur l'interface reliée au switch
ip addr add 10.1.1.1/24 dev eth0
ip link set eth0 up

# Interface VXLAN (emballe les trames dans de l'UDP/IP)
# id 10 : VNI | local : mon IP underlay | remote : IP de l'autre VTEP
# dstport 4789 : port UDP VXLAN | dev eth0 : interface underlay
ip link add vxlan10 type vxlan id 10 dstport 4789 local 10.1.1.1 remote 10.1.1.2 dev eth0
ip link set vxlan10 up

# Bridge : switch virtuel reliant l'hôte (eth1) et le tunnel (vxlan10)
ip link add br0 type bridge
ip link set br0 up
ip link set eth1 master br0
ip link set vxlan10 master br0
ip link set eth1 up
```
`router-2.sh` : `10.1.1.2/24` sur `eth0`, et `local 10.1.1.2 remote 10.1.1.1`.

### `host-1.sh` (identique en statique et en multicast)
```sh
#!/bin/sh
# host-mvachera-1 : overlay 30.1.1.0/24, pas de passerelle
ip addr add 30.1.1.1/24 dev eth0
ip link set eth0 up
```
`host-2.sh` : `30.1.1.2/24`.

| Commande | Rôle |
|---|---|
| `ip addr add <IP>/<masque> dev <iface>` | donne une IP à une interface (et crée la route du réseau, `proto kernel`) |
| `ip link set <iface> up` | allume l'interface (une interface DOWN ne fait rien passer) |
| `ip link add vxlan10 type vxlan …` | crée l'interface tunnel |
| `ip link add br0 type bridge` | crée le switch virtuel |
| `ip link set <iface> master br0` | branche l'interface dans le bridge |

---

## 4. Pratique — mode groupe (multicast)

### Principe : « flood and learn »
1. Tous les VTEP s'abonnent au groupe **`239.1.1.1`** (automatique à la création de `vxlan10`).
2. Une trame vers une MAC inconnue, ou un broadcast (ARP), est envoyée **au groupe** → tous les VTEP la reçoivent (**flood**).
3. Chaque VTEP **apprend** : « telle MAC d'hôte est derrière le VTEP de telle IP » (table **FDB**).
4. La suite part **en unicast** directement vers le bon VTEP.

Le multicast ne circule que dans l'**underlay** ; les hôtes n'en savent rien.

### `multicast/router-1.sh` — seule la ligne vxlan10 change
```sh
# group 239.1.1.1 : groupe multicast auquel tous les VTEP s'abonnent (remplace remote)
# ttl auto        : TTL des paquets multicast choisi automatiquement
ip link add vxlan10 type vxlan id 10 dstport 4789 group 239.1.1.1 dev eth0 ttl auto
```
Ligne **identique sur les deux routeurs** (plus de `local`/`remote`). Underlay, bridge et hôtes : inchangés.

### Différences avec le statique et avantages

| | Statique | Multicast |
|---|---|---|
| Comment un VTEP trouve les autres | IP écrite à la main (`remote`) | abonnement à un groupe commun |
| Broadcasts (ARP) de l'overlay | envoyés en unicast à l'unique VTEP distant | envoyés au groupe → tous les VTEP |
| Apprentissage MAC → VTEP | non nécessaire (un seul distant) | automatique (flood and learn) |
| Config | différente sur chaque routeur | identique sur tous les routeurs |
| Ajouter un VTEP | modifier tous les autres | il suffit de l'abonner au groupe |

**Avantages :** configuration plus simple et identique partout, découverte automatique, passe à l'échelle avec de nombreux VTEP.
**Limites :** l'underlay doit supporter le multicast ; l'apprentissage se fait en inondant. → En partie 3, **BGP EVPN** remplace ce mécanisme : les VTEP s'annoncent directement leurs MAC via BGP.

---

## 5. Démonstration en soutenance

1. **Importer le projet :** *File → Import portable project* → `P2.gns3project` (si un projet du même nom est ouvert, le fermer ou donner un autre nom). Les images Docker doivent exister localement (`docker build` des Dockerfiles de P1, mêmes noms).
2. **Lancer les machines :** bouton ▶ ; accès par double-clic (console telnet).
3. **Configurer :** coller les scripts (statique ou multicast) dans les 4 consoles.
4. **Vérifier :**

| Commande | Machine | Ce qu'on montre |
|---|---|---|
| `ping -c 3 30.1.1.2` | host-1 | ça marche, `ttl=64` |
| `ip -d link show vxlan10` | routeurs | `vxlan id 10`, `remote …` ou `group 239.1.1.1`, `mtu 1450` |
| `ip link show master br0` | routeurs | `eth1` et `vxlan10` dans `br0` |
| `ip a` / `ip route` | routeurs | IP et état des interfaces / route `10.1.1.0/24 dev eth0` |
| `brctl showmacs br0` | routeurs | table MAC du bridge |
| `bridge fdb show dev vxlan10` | routeurs | table MAC → VTEP |
| `ip neigh flush all` | host-1 | vider le cache ARP pour revoir l'ARP passer |

5. **Inspection de paquets (obligatoire) :** clic droit sur le câble router-1 ↔ switch → *Start capture*, puis ping.
   - On voit : `Ethernet` → `IP 10.1.1.1 → 10.1.1.2` → `UDP 4789` → `VXLAN (VNI 10)` → `Ethernet` → `IP 30.1.1.1 → 30.1.1.2` → `ICMP`.
   - 148 octets = ping de 98 octets + 50 octets VXLAN.
   - **En multicast :** l'ARP part vers **`239.1.1.1`** (MAC extérieure `01:00:5e:01:01:01`), puis les pings en **unicast** vers `10.1.1.2`.

### Lire les tables
**`brctl showmacs br0`** (router-1) : port 1 = `eth1`, port 2 = `vxlan10`. MAC de host-1 sur le port 1, MAC de host-2 sur le port 2 (de l'autre côté du tunnel). `is local? yes` = MAC du routeur lui-même. `ageing timer` = secondes depuis la dernière trame (oubli après 300 s).

**`bridge fdb show dev vxlan10`** (multicast) :
```
00:00:00:00:00:00 dst 239.1.1.1 via eth0 self permanent  ← par défaut : inconnu/broadcast → groupe (flood)
02:42:7a:46:54:00 dst 10.1.1.2 self                      ← appris : host-2 est derrière le VTEP 10.1.1.2
```
La **FDB** associe la **MAC d'un hôte distant à l'IP du VTEP** derrière lequel il se trouve (table L2). Ce n'est pas la table de routage (réseaux IP → sortie, L3).

---

## 6. Questions pièges

| Question | Réponse |
|---|---|
| Pourquoi deux routeurs entre des hôtes du même sous-réseau ? | Mise en situation : deux sites éloignés reliés par un réseau routé. VXLAN les met sur le même réseau local. |
| Pourquoi pas d'IP sur `eth1`/`br0`/`vxlan10` ? | Ce sont des ports de switch (L2) ; les routeurs ne routent pas l'overlay. |
| `vxlan10` est-il un switch ? | Non : interface de type tunnel (emballe/déballe), branchée dans le switch `br0`. |
| Le VNI 10 peut-il entrer en conflit avec celui d'un autre réseau ? | Non : il n'a de sens que dans sa propre infrastructure, entre ses propres VTEP. |
| Le multicast arrive-t-il aux hôtes ? | Non : seulement aux routeurs (VTEP), qui déballent et transmettent aux hôtes via `br0`. |
| L'ARP est-il envoyé à chaque paquet ? | Non : la réponse est gardée dans le cache ARP quelques minutes. |
| VXLAN est-il chiffré ? | Non : l'underlay doit être de confiance. |