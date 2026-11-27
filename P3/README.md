# BADASS — Partie 3 : Discovering BGP with EVPN

## 0. Rendu

```
P3/
├── router-1.conf                 # config vtysh du spine / route reflector
├── router-2.conf  router-2.sh    # leaf : config vtysh + VXLAN/bridge (Linux)
├── router-3.conf  router-3.sh
├── router-4.conf  router-4.sh
├── host-1.sh  host-2.sh  host-3.sh
└── P3.gns3project                # export ZIP, Include base images
```
Sur chaque routeur : `vtysh`, coller le `.conf`, `exit`, puis (leafs) coller le `.sh`.

---

## 1. L'idée de la partie

En partie 2, un VTEP trouvait les autres soit **à la main** (statique), soit en **inondant** un groupe multicast. En partie 3, **chaque VTEP annonce lui-même via BGP** quels hôtes il a derrière lui. C'est l'architecture d'un **vrai datacenter** (le sujet : « a small data center »).

Trois couches empilées :

| Couche | Rôle | Outil |
|---|---|---|
| **Underlay** | tous les routeurs se joignent | IP + **OSPF** |
| **Plan de contrôle** | les VTEP s'annoncent VNI et MAC des hôtes | **BGP EVPN** + route reflector |
| **Plan de données** | transporter les trames des hôtes | **VXLAN** (VNI 10) |

- **OSPF** dit **comment joindre** chaque routeur.
- **BGP EVPN** dit **derrière quel VTEP** se trouve chaque hôte.
- **VXLAN** transporte les trames.

---

## 2. Topologie

```
                    router-1 (spine / RR)   lo 1.1.1.1
          eth0 10.1.1.1   eth1 10.1.1.5   eth2 10.1.1.9
              |                |                |
          eth0 10.1.1.2   eth1 10.1.1.6   eth2 10.1.1.10
          router-2         router-3         router-4        ← leafs (VTEP)
          lo 1.1.1.2       lo 1.1.1.3       lo 1.1.1.4
          eth1|            eth0|            eth0|
          host-1           host-2           host-3
          20.1.1.1/24      20.1.1.2/24      20.1.1.3/24
```

- **Spine** (colonne vertébrale) = router-1 : relie les leafs, joue le **route reflector**, n'a pas de VXLAN.
- **Leafs** (feuilles) = router-2/3/4 : routeurs de bordure où sont branchés les hôtes, ce sont les **VTEP**.
- Tout est dans **un seul AS : AS 1**.

### Underlay : 3 sous-réseaux `/30`
Pas de switch : chaque câble spine ↔ leaf est un **réseau local séparé**, donc un **sous-réseau** séparé.
- `/30` = 4 adresses (réseau, 2 utilisables, broadcast) → parfait pour un lien entre **deux** routeurs.
- Les sous-réseaux commencent à un multiple de leur taille : `10.1.1.0/30`, `10.1.1.4/30`, `10.1.1.8/30`.
- Les leafs n'étant pas dans le même sous-réseau, il faut **OSPF** pour router entre eux.

### Loopbacks `/32`
Interface **virtuelle interne** (`lo`), reliée à aucun câble, **toujours active**. En `/32` = une seule adresse = **identité stable du routeur**.
- Le spine a 3 IP de câble ; sa loopback `1.1.1.1` le désigne **lui**, quel que soit le câble.
- Si un câble tombe (datacenter avec plusieurs chemins), la loopback reste joignable par un autre chemin.
- Utilisée pour les **sessions BGP** et comme **adresse des VTEP** (source des tunnels VXLAN).
- Chaque loopback doit être **unique**.

### Overlay : UN seul sous-réseau
Les 3 hôtes sont dans **`20.1.1.0/24`** (VNI 10). Côté leaf, l'interface vers l'hôte est mise dans le bridge `br0` avec `vxlan10` : les tunnels relient les 3 câbles d'hôtes en **un seul réseau local virtuel**.

---

## 3. Théorie (questions de la correction)

### 3.1 Qu'est-ce que BGP EVPN ?

**BGP** (Border Gateway Protocol) : protocole qui permet aux routeurs de s'échanger des informations de joignabilité. Les voisins sont **déclarés à la main** et parlent via une **session** = connexion **TCP port 179** maintenue ouverte (messages OPEN, UPDATE, KEEPALIVE).
- **eBGP** : sessions entre AS différents (usage d'Internet).
- **iBGP** : sessions dans le **même AS** → notre cas (tout en AS 1).

**EVPN** (Ethernet VPN, RFC 7432) : **extension de BGP** qui lui permet de transporter des **informations L2** au lieu de seules routes IP : **MAC des hôtes, VNI, adresse du VTEP**.

**BGP EVPN = le plan de contrôle de VXLAN** : chaque VTEP annonce par BGP ses VNI et les MAC de ses hôtes ; les autres VTEP savent ainsi à l'avance **où envoyer** chaque trame. Il remplace le statique (liste écrite à la main) et le multicast (inondation) de la partie 2.

Pour retenir :
- **iBGP / eBGP** = **avec qui** on parle (même AS ou non) ;
- **EVPN** = **de quoi** on parle (infos L2/VXLAN) ;
- dans la config : `remote-as 1` → iBGP ; `address-family l2vpn evpn` → EVPN.

Les messages BGP sont des **paquets IP normaux** (`1.1.1.4 → 1.1.1.1`, TCP 179), routés grâce à OSPF, **pas emballés en VXLAN**. Seul le trafic des hôtes passe en VXLAN.

### 3.2 Le principe du route reflector

En **iBGP**, un routeur **ne répète pas** à ses voisins iBGP ce qu'il a appris d'un autre voisin iBGP (anti-boucle). Sans aide, chaque routeur devrait avoir une session avec **tous** les autres (*full mesh* : n×(n−1)/2 sessions, ingérable).

Le **route reflector** (RR) a le droit de **répéter** :
1. chaque leaf a **une seule session**, avec le RR (`1.1.1.1`) ;
2. un leaf annonce ses hôtes au RR ;
3. le RR **réfléchit** l'annonce vers les autres leafs (ses *clients*).

Comme un groupe de discussion : on envoie une fois, tout le monde reçoit.
- Le RR ne fait passer **que les annonces**, **pas le trafic** : les paquets des hôtes vont de leaf à leaf (via le spine, qui les fait suivre comme de simples paquets IP).
- Intérêt : config simple (1 voisin par leaf), facile d'ajouter un leaf.
- Dans la config : `neighbor 1.1.1.x route-reflector-client` sur le spine.

### 3.3 VTEP

**VXLAN Tunnel End Point** : l'équipement à chaque bout d'un tunnel VXLAN, qui **emballe** les trames des hôtes dans de l'UDP/IP et les **déballe** à l'arrivée. Ici : les **leafs** (router-2/3/4), concrètement leur interface `vxlan10`. Adresse du VTEP = **sa loopback** (`local 1.1.1.x`). Le spine n'est pas un VTEP.

### 3.4 VNI

**VXLAN Network Identifier** : numéro du réseau virtuel (24 bits, ~16 millions possibles). Ici **VNI 10**. Même numéro sur tous les VTEP d'un réseau virtuel, différent pour des réseaux séparés. Les hôtes ne le connaissent pas : il n'existe que dans l'emballage. Visible dans les routes EVPN via **`RT:1:10`** (AS 1, VNI 10).

### 3.5 Routes type 2 et type 3

| | **Type 3** (*Inclusive Multicast Ethernet Tag*) | **Type 2** (*MAC/IP Advertisement*) |
|---|---|---|
| Annonce | « je suis un VTEP, j'ai le VNI 10, voici mon adresse » | « la MAC (et parfois l'IP) de tel hôte est derrière moi » |
| Forme | `[3]:[0]:[32]:[1.1.1.2]` | `[2]:[0]:[48]:[02:42:a7:44:c8:00]` |
| Quand | dès que le VXLAN est configuré sur le leaf (même sans hôte) | dès que le leaf voit passer une trame d'un hôte (même sans IP) |
| Sert à | savoir **quels VTEP** participent au VNI → à qui envoyer les **broadcasts** (ARP) | savoir **où envoyer** le trafic vers un hôte précis |
| Remplace (P2) | `remote` / `group` | l'apprentissage par inondation |

- `[48]` = longueur d'une MAC (48 bits) ; `[32]` = longueur d'une IPv4.
- Lecture d'une ligne : `*>` = valide et meilleure ; `i` = apprise en iBGP (via le RR) ; `32768` = annonce locale du routeur lui-même.
- **Broadcast (ARP) sans multicast** : le leaf de départ fait **une copie emballée pour chaque VTEP** de la liste type 3 (*ingress replication*). Le spine ne fait que transmettre.

### 3.6 OSPF (underlay)

Protocole de routage **interne**, à **état de liens** :
1. **Hello** toutes les 10 s sur chaque interface OSPF (multicast `224.0.0.5`) → découverte des **voisins** (routeurs câblés directement). Pas de question/réponse : chacun écoute les Hello des autres ; 40 s sans Hello → voisin déclaré mort.
2. Chaque routeur décrit ses liens dans un **LSA**, **inondé** à toute l'area → tous ont **la même carte**.
3. **ospfd** calcule le **chemin de coût le plus bas** (algorithme de **Dijkstra/SPF** ; coût ≈ inverse du débit) vers chaque réseau.
4. **zebra** installe ces routes (`O` dans `show ip route`).
5. En cas de panne, recalcul immédiat.

- **Area** : zone OSPF ; découper un grand réseau en areas limite la taille de la carte et des calculs. **Area 0** = zone principale ; ici tout en area 0.
- `network 10.1.1.8/30 area 0` = OSPF actif sur les interfaces de ce réseau (Hello) et annonce de ce réseau.
- Rôle ici : rendre **toutes les loopbacks joignables**, pour les sessions BGP et les tunnels VXLAN.

### 3.7 Fonctionnement attendu de la topologie

1. **OSPF** : chaque routeur apprend les routes vers toutes les loopbacks et liens (`via 10.1.1.9, eth2` sur router-4, comme page 11 du sujet).
2. **BGP** : chaque leaf ouvre une session iBGP avec le RR, de loopback à loopback.
3. **VXLAN configuré** → chaque leaf annonce une **route type 3** ; le RR les réfléchit → chaque leaf connaît les autres VTEP du VNI 10.
4. **Un hôte démarre** → il envoie du trafic IPv6 automatique (adresse `fe80::`, sans aucune config) → son leaf apprend sa MAC dans `br0` → **route type 2** annoncée et réfléchie.
5. **host-1 ping host-2** :
   - ARP de host-1 (broadcast) → copié vers les VTEP des routes type 3 ;
   - host-2 répond ; les trames suivantes partent directement vers le VTEP indiqué par la route type 2 ;
   - trame emballée : IP `1.1.1.2 → 1.1.1.3`, UDP 4789, VXLAN VNI 10 ; routée via le spine grâce à OSPF ; déballée par router-3 → host-2.
   - **`ttl=64`** : pour les hôtes, aucun routeur traversé.

---

## 4. Pratique — démonstration dans l'ordre du barème

### 4.1 Montrer les fichiers de config
Les `.conf` (vtysh) et `.sh` (Linux) de `P3/`, commentés.

### 4.2 Importer le projet
*File → Import portable project* → `P3/P3.gns3project` (fermer le projet du même nom s'il est ouvert, ou donner un autre nom).
Prérequis : images construites localement avec les mêmes noms (`docker build -t host-badass P1/host`, `docker build -t router-badass P1/router`).

### 4.3 Lancer les machines
Démarrer **les 4 routeurs uniquement** (clic droit → *Start*). **Les hôtes restent arrêtés** (= « disable all HOST machines »). Accès : double-clic → console.

### 4.4 Configurer les routeurs
Sur chaque routeur : `vtysh` → coller `router-X.conf` → `exit` → (leafs) coller `router-X.sh`.

Vérifications (dans vtysh) :
```
show ip ospf neighbor     # voisins en Full (3 sur le spine, 1 sur chaque leaf)
show ip route             # routes O vers 1.1.1.1-4 et les 3 liens
show bgp summary          # sessions établies : un temps dans Up/Down (pas Active)
```

### 4.5 Hôtes arrêtés → seulement des routes type 3
```
show bgp l2vpn evpn
```
→ uniquement `[3]:[0]:[32]:[1.1.1.2]`, `[1.1.1.3]`, `[1.1.1.4]`. **Aucune type 2.**

### 4.6 Démarrer UN seul hôte, sans IP → une route type 2
Démarrer host-1 (sans rien configurer), attendre quelques secondes, puis sur un leaf :
```
show bgp l2vpn evpn
```
→ apparition de `[2]:[0]:[48]:[MAC de host-1]` avec next hop `1.1.1.2`.
Explication : l'hôte envoie du trafic IPv6 automatique (`fe80::`) ; son leaf voit la MAC source dans `br0`, l'apprend et l'annonce par BGP (route réfléchie par le RR). Aucune IPv4 nécessaire.

### 4.7 Démarrer tous les hôtes et leur donner une IP
Coller `host-1.sh`, `host-2.sh`, `host-3.sh` → une type 2 par hôte apparaît.

### 4.8 Ping + inspection de paquets
Wireshark : clic droit sur le câble **router-1 ↔ router-2** → *Start capture*. Depuis host-1 :
```sh
ping -c 3 20.1.1.2
```
Dans un paquet ICMP (148 octets = 98 + 50 d'emballage) :
```
Ethernet II                 ← trame extérieure (MAC des routeurs du câble)
IP 1.1.1.2 → 1.1.1.3        ← de VTEP à VTEP (loopbacks)
UDP dst 4789
VXLAN, VNI: 10              ← VXLAN ID = 10
Ethernet II                 ← trame de host-1, intacte (sa MAC = celle de la route type 2)
IP 20.1.1.1 → 20.1.1.2
ICMP
```
On voit aussi :
- **`OSPF Hello Packet`** (exigé par le barème) ;
- `BGP UPDATE` sur TCP 179 : le plan de contrôle, **sans VXLAN** ;
- `ARP Who has 10.1.1.x?` (42 octets) : ARP de l'underlay, sur ce seul câble ;
- `ARP Who has 20.1.1.2?` (92 octets) : ARP de host-1 emballé en VXLAN, copié vers les VTEP.

### Commandes utiles
| Commande (vtysh) | Ce qu'elle montre |
|---|---|
| `show running-config` | toute la config FRR |
| `show ip ospf neighbor` | voisins OSPF et leur état (`Full`) |
| `show ip route` | table de routage (`C` = connecté, `O` = OSPF) |
| `show bgp summary` | sessions BGP (`Active` = pas établie ; un temps = établie) |
| `show bgp l2vpn evpn` | routes EVPN type 2 et type 3 |
| `show evpn vni` | VNI connus localement |
| `show evpn mac vni all` | MAC apprises (locales et distantes) |

---

## 5. Explication des configs

### Spine (`router-1.conf`)
```
router bgp 1                               ! je fais du BGP, je suis dans l'AS 1
 neighbor 1.1.1.2 remote-as 1              ! voisin 1.1.1.2, même AS → iBGP
 neighbor 1.1.1.2 update-source lo         ! je lui parle depuis ma loopback (1.1.1.1)
 ...
 address-family l2vpn evpn                 ! partie EVPN
  neighbor 1.1.1.2 activate                ! échanger les infos EVPN avec lui
  neighbor 1.1.1.2 route-reflector-client  ! lui répéter les annonces des autres
```
- `update-source lo` est indispensable : sinon la session partirait de l'IP du câble et ne correspondrait pas à l'adresse attendue par l'autre côté.
- Un voisin BGP n'a pas besoin d'être câblé directement : il suffit qu'il soit joignable (grâce à OSPF).

### Leafs (`router-X.conf` + `router-X.sh`)
```
neighbor 1.1.1.1 remote-as 1 / update-source lo / activate   ! une session, vers le RR
advertise-all-vni                                             ! annonce VNI (type 3) et MAC (type 2)
```
```sh
ip link add vxlan10 type vxlan id 10 dstport 4789 local 1.1.1.2 nolearning
```
| | P2 statique | P2 multicast | **P3 EVPN** |
|---|---|---|---|
| Trouver les autres VTEP | `remote` | `group 239.1.1.1` | **routes type 3** (BGP) |
| Source du tunnel | IP du câble | auto | **`local` = loopback** |
| Apprendre les MAC distantes | trafic | trafic | **`nolearning`** : routes type 2 (BGP) |

---

## 6. Questions pièges

| Question | Réponse |
|---|---|
| Pourquoi un seul AS ? | Le sujet simule un datacenter : tout appartient à une organisation. BGP sert ici pour EVPN, pas pour joindre d'autres AS. |
| Pourquoi BGP et pas seulement OSPF ? | OSPF ne transporte que des routes IP entre routeurs ; BGP (extensible) transporte, avec EVPN, les MAC et VNI des hôtes. |
| Le spine est-il un VTEP ? | Non : pas de VXLAN, il relaie les annonces BGP et fait suivre les paquets. |
| Pourquoi des `/30` ? | Un lien = deux routeurs = 2 adresses utilisables suffisent ; chaque câble est son propre sous-réseau. |
| Pourquoi des loopbacks ? | Identité stable, indépendante des câbles ; utilisée par BGP et comme adresse VTEP. |
| ARP existe-t-il encore ? | Oui : il trouve une MAC sur un réseau local. Il reste sur un câble (underlay) ou est copié vers les seuls VTEP du VNI (overlay). |
| Les messages BGP passent-ils en VXLAN ? | Non : paquets IP normaux sur TCP 179, routés par OSPF. |
| Pourquoi une type 2 sans IP sur l'hôte ? | L'hôte émet du trafic IPv6 automatique ; le leaf apprend sa MAC source. |
| `Active` dans `show bgp summary` ? | La session n'est **pas** établie (le routeur tente de se connecter). |
| `ttl=63` entre loopbacks, `ttl=64` entre hôtes ? | Entre loopbacks on traverse vraiment le spine (routage) ; entre hôtes, le spine est invisible (VXLAN). |