# BADASS — *BGP At Doors of Autonomous Systems is Simple*

> Projet d'administration réseau (école 42) : simuler et configurer un réseau
> de datacenter avec **GNS3** et **Docker**, pour découvrir **VXLAN** et
> **BGP EVPN** — les briques qui font communiquer les machines dans les
> datacenters et sur Internet.

L'objectif part des acquis de *NetPractice* et va plus loin : construire une
topologie réseau de A à Z, la câbler dans GNS3, puis la configurer à la main
jusqu'à faire dialoguer des hôtes séparés par des routeurs comme s'ils étaient
sur le même switch.

---

## 🧰 Stack technique

| Outil | Rôle |
|---|---|
| **GNS3** | simulateur réseau : topologie, câbles virtuels, consoles, capture Wireshark |
| **Docker** | chaque machine (hôte / routeur) est un conteneur |
| **Alpine Linux + BusyBox** | image des hôtes (légère, outils réseau de base) |
| **FRRouting (FRR)** | image des routeurs : `zebra`, `bgpd`, `ospfd`, `isisd` |
| **VXLAN (RFC 7348)** | tunnels L2-over-L3 (overlay) |
| **BGP EVPN (RFC 7432) + OSPF** | plan de contrôle du datacenter |

---

## 📁 Structure du dépôt

```
.
├── P1/   Configuration GNS3 avec Docker (les deux images)
├── P2/   Découverte d'un VXLAN (mode statique puis multicast)
└── P3/   Découverte de BGP avec EVPN (spine / leaf + route reflector)
```

Chaque partie contient ses **fichiers de configuration commentés**, l'**export
GNS3** (`*.gns3project`, ZIP avec les images) et un **README détaillé** servant
de fiche de révision.

---

## 🧩 Les trois parties

### P1 — GNS3 configuration with Docker
Construction des **deux images Docker** réutilisées dans tout le projet :
- un **hôte** Alpine (shell + BusyBox) ;
- un **routeur** FRR avec les démons **BGP, OSPF et IS-IS** activés.

Point clé : **aucune IP n'est configurée par défaut** — chaque partie amène ses
propres adresses. → [détails](P1/README.md)

### P2 — Discovering a VXLAN
Deux hôtes du **même sous-réseau** (`30.1.1.0/24`) mais **séparés par des
routeurs** doivent se parler comme en L2. Comme une trame Ethernet ne traverse
pas un routeur, on monte un **tunnel VXLAN (VNI 10)** entre deux VTEP :
- **underlay** `10.1.1.0/24` entre les routeurs ;
- **overlay** `30.1.1.0/24` pour les hôtes (les routeurs n'y ont pas d'IP) ;
- d'abord en **statique** (`remote`), puis en **multicast dynamique**
  (`group 239.1.1.1`). → [détails](P2/README.md)

### P3 — Discovering BGP with EVPN
Architecture **spine / leaf** d'un petit datacenter. Chaque VTEP **annonce
lui-même** via BGP les hôtes qu'il héberge, au lieu d'inonder le réseau.
Trois couches empilées :

| Couche | Rôle | Outil |
|---|---|---|
| Underlay | tous les routeurs se joignent | IP + **OSPF** |
| Plan de contrôle | les VTEP s'annoncent VNI + MAC | **BGP EVPN** + **route reflector** |
| Plan de données | transport des trames | **VXLAN** (VNI 10) |

Le **spine** joue le rôle de **route reflector** (iBGP, AS 1) ; les **leafs**
apprennent automatiquement les adresses MAC via les routes **EVPN type 2/3**.
→ [détails](P3/README.md)

---

## 🚀 Lancer un projet

1. Installer **GNS3** et **Docker** dans une VM.
2. Construire les images (voir [`P1/README.md`](P1/README.md)) et les importer
   dans GNS3.
3. Ouvrir l'export de la partie voulue : **File → Import portable project** →
   `PX/PX.gns3project`.
4. Démarrer les machines, ouvrir les consoles et **coller les scripts** de
   configuration (les conteneurs ne gardent pas la config au redémarrage).

---

## 🧠 Notions couvertes

Couches **L2 / L3**, ARP, tables de routage · **VXLAN / VTEP / VNI**, overlay vs
underlay · **BGP** (eBGP/iBGP, AS, sessions TCP 179), **route reflector** ·
**OSPF** (link-state, Dijkstra) · **EVPN** (routes type 2 et type 3) ·
**FRRouting** (`zebra`, `bgpd`, `ospfd`, `isisd`, `vtysh`) · **Docker** &
**GNS3**.

---

## 👥 Auteurs

Projet réalisé en groupe — logins 42 : **apintus**, **mvachera**.
