#!/bin/sh
# router-mvachera-2 : VTEP de droite - VXLAN multicast dynamique (VNI 10)

# --- Underlay : IP sur l'interface reliée au switch ---
ip addr add 10.1.1.2/24 dev eth0
ip link set eth0 up

# --- Interface VXLAN : emballe les trames dans de l'UDP/IP ---
# id 10      : VNI (numéro du réseau virtuel)
# group 239.1.1.1   : groupe multicast auquel tous les VTEP s'abonnent
# ttl auto   : TTL des paquets multicast choisi automatiquement
# dstport    : port UDP standard de VXLAN
# dev eth0   : interface de l'underlay à utiliser
ip link add vxlan10 type vxlan id 10 dstport 4789 group 239.1.1.1 dev eth0 ttl auto
ip link set vxlan10 up

# --- Bridge : switch virtuel reliant l'hôte (eth1) et le tunnel (vxlan10) ---
ip link add br0 type bridge
ip link set br0 up
ip link set eth1 master br0
ip link set vxlan10 master br0
ip link set eth1 up
