# BADASS — Partie 1 : notions et soutenance

> Fiche de révision pour la soutenance : vue d'ensemble du projet, théorie de la partie 1, et démonstration pratique.

---

## 0. Instructions générales (vérifié en début de soutenance)

- Les dossiers **`P1`, `P2`, `P3`** sont **à la racine du dépôt git**.
- Chaque dossier contient **tous les fichiers de configuration** nécessaires (Dockerfiles commentés, export GNS3…).
- Lancer GNS3 : `gns3`

Structure attendue pour la partie 1 :
```
P1/
├── host/Dockerfile       # image hôte (commentée)
├── router/Dockerfile     # image routeur (commentée)
└── P1.gns3project        # export GNS3 (ZIP, avec les images)
```

---

## 1. Vue d'ensemble du projet

### 1.1 Le fonctionnement de base de GNS3

**GNS3 (Graphical Network Simulator 3)** est un logiciel de **simulation de réseau**. Il permet de construire un réseau virtuel sur un PC, sans matériel réel.

- On **glisse-dépose** des machines (PC, routeurs, switchs) sur un plan de travail et on les relie avec des **câbles virtuels**.
- Chaque machine est un vrai système qui tourne : ici un **conteneur Docker**.
- On peut ouvrir une **console** sur chaque machine pour la configurer, et **capturer le trafic** d'un câble avec Wireshark.

GNS3 est composé de deux parties :
| Composant | Rôle |
|---|---|
| **Client** (GUI) | l'interface graphique où l'on dessine la topologie |
| **Serveur** | lance réellement les machines (conteneurs Docker, VM) et simule les câbles (via `ubridge`) |

Dans notre cas, client et serveur tournent tous les deux en local dans la VM (`127.0.0.1:3080`).

### 1.2 Fonctionnement global et intérêt de BGP

**BGP (Border Gateway Protocol)** est un **protocole de routage** : il permet aux routeurs d'échanger des informations sur les réseaux qu'ils savent joindre.

**Fonctionnement :**
- Le réseau est découpé en **AS (Autonomous Systems)** : un ensemble de réseaux géré par une même organisation (un opérateur, une entreprise), identifié par un numéro d'AS.
- Les voisins BGP sont **configurés manuellement** (on indique l'IP du voisin).
- Deux voisins ouvrent une **session TCP sur le port 179**.
- Ils s'échangent des messages **UPDATE** : « je peux joindre tel réseau, passe par moi », avec des attributs (chemin d'AS traversés, next-hop…).
- **eBGP** : entre deux AS différents. **iBGP** : à l'intérieur d'un même AS.
- En iBGP, un **route reflector** évite d'avoir à relier tous les routeurs entre eux : chaque routeur parle seulement au reflector, qui redistribue les routes.

**Intérêt :**
- C'est **le protocole qui fait fonctionner Internet** : il relie les AS des opérateurs entre eux.
- Il passe très bien à l'échelle (des centaines de milliers de routes).
- Il permet des **politiques de routage** (choisir par où passe le trafic).
- Il est **extensible** : il peut transporter autre chose que des routes IP. Dans BADASS (partie 3), il transporte des informations **EVPN** (quelles adresses MAC et quels VXLAN se trouvent derrière quel routeur).

### 1.3 Différences entre couche 2 et couche 3

| | **Couche 2 (L2) — liaison** | **Couche 3 (L3) — réseau** |
|---|---|---|
| Adresse | **MAC** (`aa:bb:cc:11:22:33`), fixée sur la carte réseau | **IP** (`192.168.1.10/24`), configurée |
| Unité de données | **Trame** Ethernet | **Paquet** IP |
| Portée | le **réseau local** uniquement | **entre réseaux** |
| Équipement | **Switch** | **Routeur** |
| Rôle | livrer à la **prochaine machine** du réseau local | amener le paquet jusqu'à la **destination finale** |

**Comment elles travaillent ensemble :**
- Le **paquet IP** (L3) voyage **à l'intérieur** d'une **trame Ethernet** (L2).
- L'**IP de destination** reste la même du début à la fin du trajet.
- La **MAC de destination** change à chaque saut : c'est celle du destinataire s'il est dans le réseau local, sinon celle du **routeur** (la passerelle).
- **ARP** fait le lien entre les deux : il demande sur le réseau local « qui a cette IP ? » pour obtenir la MAC correspondante.
- Une trame L2 (et les broadcasts ARP) **ne traverse pas un routeur**. C'est ce que VXLAN contourne en partie 2.

**Rappels utiles :**
- **Masque / CIDR** : `/24` = les 24 premiers bits sont la partie réseau. Deux machines avec la même partie réseau (et reliées physiquement) se parlent directement ; sinon il faut passer par un routeur.
- **Table de routage** : pour chaque réseau de destination, elle indique par quelle interface sortir et à qui donner le paquet. La route `0.0.0.0/0` est la route par défaut ; on choisit toujours la route la plus précise.
- **Interface** (`eth0`, `eth1`…) : un port réseau de la machine, qui possède une MAC et éventuellement une IP.

---

## 2. Partie 1 — Théorie

### 2.1 Qu'est-ce qu'un logiciel de routage de paquets ?

Un logiciel qui transforme une machine Linux en **routeur** : il **apprend automatiquement les routes** en discutant avec les autres routeurs (via des protocoles comme BGP, OSPF, IS-IS) et les **installe dans la table de routage** du système.

Linux sait déjà faire suivre des paquets d'après sa table de routage ; le logiciel de routage sert à **remplir et maintenir cette table** dynamiquement, au lieu de tout écrire à la main.

Nous utilisons **FRRouting (FRR)**, successeur de **Quagga**. FRR est composé de plusieurs **démons** (programmes qui tournent en tâche de fond), un par rôle :

| Démon | Rôle |
|---|---|
| **zebra** | parle au **noyau Linux** : installe dans la table de routage les routes apprises par les autres démons, et leur communique l'état des interfaces |
| **bgpd** | protocole **BGP** |
| **ospfd** | protocole **OSPF** |
| **isisd** | protocole **IS-IS** |
| staticd | routes statiques (actif par défaut) |
| watchfrr | surveille les démons et les relance s'ils plantent |

Schéma :
```
autres routeurs ⇄ bgpd / ospfd / isisd → zebra → table de routage Linux
```

On configure et observe tous ces démons depuis un shell unique : **`vtysh`** (syntaxe proche de Cisco).

### 2.2 Qu'est-ce que le service BGPD ?

**bgpd** est le **démon de FRR qui implémente BGP**. Il établit des sessions TCP (port 179) avec les voisins BGP configurés, échange les routes avec eux et transmet les meilleures à zebra.

Dans BADASS, il sert en partie 3 pour **BGP EVPN** : distribuer entre les routeurs les informations sur les VXLAN (VNI) et les adresses MAC des hôtes, avec un route reflector.

### 2.3 Qu'est-ce que le service OSPFD ?

**ospfd** est le **démon de FRR qui implémente OSPF (Open Shortest Path First)**, un protocole de routage **interne** (à l'intérieur d'un AS) de type **link-state** (à état de liens) :
1. il découvre automatiquement ses voisins en envoyant des messages **Hello** sur ses interfaces ;
2. les routeurs s'échangent la description de leurs liens ;
3. chacun construit une **carte complète** du réseau ;
4. chacun calcule le **plus court chemin** vers chaque destination (algorithme de Dijkstra).

Dans BADASS (partie 3), OSPF sert d'**underlay** : il permet aux routeurs de se joindre entre eux (via leurs adresses loopback), ce dont BGP et les tunnels VXLAN ont besoin.

### 2.4 Qu'est-ce que le service de moteur de routage (routing engine) ?

Le sujet demande « un service de moteur de routage IS-IS ». C'est **isisd**, le démon de FRR qui implémente **IS-IS (Intermediate System to Intermediate System)**.

- Comme OSPF, c'est un protocole **interne**, **link-state**, qui calcule le plus court chemin (Dijkstra).
- Différences avec OSPF : il ne fonctionne pas directement au-dessus d'IP (il utilise son propre protocole au niveau L2), et il est très utilisé chez les grands opérateurs.

Le **logiciel qui gère le routage des paquets** demandé (« zebra ou quagga ») est **zebra** : c'est lui qui installe concrètement les routes dans le noyau.

### 2.5 Qu'est-ce que Busybox ?

**BusyBox est un seul petit programme (≈ 1 Mo) qui regroupe des versions allégées de centaines de commandes Unix** : shell (`sh`), fichiers (`ls`, `cp`, `cat`, `vi`…), réseau (`ping`, `ip`, `ifconfig`, `route`…).

- Chaque commande est un **lien symbolique** vers le binaire `busybox` (ex. `/bin/ping -> /bin/busybox`).
- Il est léger car le **code commun n'existe qu'une fois** et les commandes ne gardent que les options essentielles.
- C'est l'outil standard des systèmes minimalistes : conteneurs, box internet, routeurs, embarqué.
- **Alpine Linux** est construite autour de BusyBox, ce qui en fait une bonne base pour nos images.
- BusyBox est **dans l'image** (donc dans chaque conteneur), pas sur la VM.

Vérifications possibles dans un conteneur :
```sh
ls -l /bin/ping      # -> /bin/busybox
busybox --list       # liste des commandes fournies
```

---

## 3. Partie 1 — Pratique

### 3.1 Mettre en place les images Docker

#### Image hôte — `P1/host/Dockerfile`
```dockerfile
# Image host : Alpine, qui contient directement busybox
FROM alpine:latest

# Lance automatiquement un shell au run du conteneur
CMD ["/bin/sh"]
```
**Explication :** l'hôte joue le rôle d'un **PC** dans le réseau. Il lui faut seulement un shell et les outils réseau de base (`ping`, `ip`), fournis par BusyBox. Aucune IP n'est configurée par défaut (exigence du sujet).

#### Image routeur — `P1/router/Dockerfile`
```dockerfile
# Image routeur : image officielle FRRouting (basée sur Alpine, contient busybox)
# FRR fournit zebra (gestion des routes) et les démons des protocoles de routage
FROM frrouting/frr:latest

# Active les démons BGP, OSPF et IS-IS dans /etc/frr/daemons
# (par défaut seul zebra est actif : on remplace "=no" par "=yes")
RUN sed -i -e 's/bgpd=no/bgpd=yes/' \
           -e 's/ospfd=no/ospfd=yes/' \
           -e 's/isisd=no/isisd=yes/' \
           /etc/frr/daemons

# Crée le fichier de config de vtysh (vide) pour supprimer l'avertissement au lancement
RUN touch /etc/frr/vtysh.conf

# Au run du conteneur : démarre FRR et ses démons, puis ouvre un shell
# pour pouvoir accéder au routeur depuis la console GNS3
CMD ["/bin/sh", "-c", "/usr/lib/frr/frrinit.sh start && exec /bin/sh"]
```
**Explication :** le routeur contient **FRR** avec zebra, bgpd, ospfd et isisd actifs, plus BusyBox. Le point clé : dans l'image officielle, **bgpd, ospfd et isisd sont désactivés par défaut** dans `/etc/frr/daemons`, d'où le `sed`. Aucune IP ni config de routage par défaut : elles seront ajoutées dans les parties 2 et 3.

#### Construire et tester les images
```bash
cd P1/host   && docker build -t host-badass .
cd ../router && docker build -t router-badass .

docker images                                   # les deux images apparaissent
docker run --rm -it host-badass                 # test de l'hôte
docker run --rm -it --privileged router-badass  # test du routeur
```
- **Image** = le modèle construit depuis le Dockerfile. **Conteneur** = une machine lancée depuis cette image.
- `CMD` = la commande lancée automatiquement au démarrage du conteneur.
- `-it` = branche un terminal interactif sur le conteneur (`-i` garde l'entrée ouverte, `-t` crée un terminal).
- `--rm` = supprime le conteneur à la sortie.
- `--privileged` = autorise le conteneur à modifier sa table de routage (nécessaire pour zebra ; GNS3 le fait automatiquement).

### 3.2 Importer les images Docker dans GNS3

1. **Edit → Preferences → Docker → Docker containers → New**
2. Choisir **« Run this Docker container on the local server »**
3. Sélectionner l'image (**`host-badass:latest`** puis **`router-badass:latest`**)
4. Lui donner un nom
5. **Adaptateurs** (= nombre d'interfaces réseau `eth0`, `eth1`…) : **1** pour l'hôte, **plusieurs** (ex. 4) pour le routeur
6. **Start command** et **Environment** : laisser vides (c'est le `CMD` du Dockerfile qui est utilisé)
7. **Console type** : **telnet**
8. **Finish** → les modèles apparaissent dans la liste des machines à gauche

### 3.3 Activer les machines dans GNS3

1. **File → New blank project** (`P1`)
2. Glisser un **hôte** et un **routeur** sur le plan de travail
3. Les renommer **avec le login** (clic droit → *Change hostname*) : `host-mvachera-1`, `router-mvachera-1`
4. Démarrer avec le bouton **▶ vert** (*Start all nodes*) → les voyants passent au **vert** dans *Topology Summary*

### 3.4 Accéder aux machines dans GNS3

- **Double-cliquer** sur la machine (ou clic droit → *Console*).
- GNS3 ouvre un terminal connecté en **telnet** à la console du conteneur (ex. `localhost:5000`), qui donne directement le shell `/ #`.
- C'est l'équivalent du `-it` de `docker run`, mais à travers GNS3.
- Les processus `/gns3/bin/busybox sh` visibles dans `ps` sont le BusyBox injecté par GNS3 pour faire fonctionner cette console.

### 3.5 Montrer que les services demandés sont actifs

**Sur le routeur :**
```sh
ps
```
On doit voir :
```
/usr/lib/frr/watchfrr ... zebra bgpd ospfd isisd staticd
/usr/lib/frr/zebra ...
/usr/lib/frr/bgpd ...
/usr/lib/frr/ospfd ...
/usr/lib/frr/isisd ...
```
```sh
vtysh -c "show running-config"   # FRR répond : les démons sont joignables
hostname                         # router-mvachera-1 (login présent)
cat /etc/frr/daemons             # bgpd=yes, ospfd=yes, isisd=yes
```

**Sur l'hôte :**
```sh
ps          # le shell tourne
hostname    # host-mvachera-1
ip a        # interfaces présentes, aucune IP configurée par défaut (hors lo)
```

---

## 4. Rendu de la partie 1

1. **Arrêter les machines** (bouton ■ rouge) — l'export est impossible sinon.
2. **File → Export portable project**
   - cocher **Include base images**
   - compression : **ZIP compression (deflate)**
   - fichier : `/home/apintus/badass/P1/P1.gns3project` (un `.gns3project` est déjà un ZIP ; le `~` ne fonctionne pas dans la fenêtre GNS3, mettre le chemin complet)
3. Vérifier : `ls -lh P1/`
4. Mettre `P1/` à la **racine du dépôt git**, puis `git add P1 && git commit && git push`.

---

## 5. Questions pièges probables

| Question | Réponse courte |
|---|---|
| Différence client / serveur GNS3 ? | Le client dessine, le serveur lance les machines et simule les câbles. |
| Les câbles GNS3 sont-ils physiques ? | Non, virtuels (gérés par `ubridge`), mais se comportent comme de vrais câbles Ethernet. |
| Pourquoi Alpine ? | Image très légère (≈ 8 Mo) qui contient BusyBox. |
| Pourquoi le `sed` dans le Dockerfile routeur ? | bgpd, ospfd, isisd sont à `no` par défaut dans `/etc/frr/daemons`. |
| Rôle de zebra vs bgpd/ospfd ? | Les démons de protocole **trouvent** les routes, zebra les **installe** dans le noyau. |
| Qu'est-ce qu'un démon ? | Un programme en tâche de fond qui attend des événements (souvent suffixé `d`). |
| À quoi sert `vtysh` ? | Shell unique pour configurer et interroger tous les démons FRR. |
| Différence OSPF / BGP ? | OSPF : interne, automatique (Hello), plus court chemin. BGP : voisins configurés, TCP 179, entre AS, politiques, très extensible. |
| Un adaptateur dans GNS3 ? | Une interface réseau (`eth0`…) = un câble branchable. |
| Pourquoi aucune IP par défaut ? | Exigence du sujet : les images servent aux parties 2 et 3, chaque topologie a ses propres adresses. |