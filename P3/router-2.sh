#!/bin/sh
# router-mvachera-2 : VXLAN + bridge (VTEP)

# Bridge : switch virtuel reliant l'hôte et le tunnel
ip link add br0 type bridge
ip link set br0 up

# VXLAN VNI 10
# local 1.1.1.2 : la loopback sert d'adresse au VTEP (celle annoncée par BGP)
# nolearning    : les MAC distantes sont fournies par BGP EVPN, pas apprises par inondation
# pas de remote ni de group : BGP EVPN fournit la liste des autres VTEP (routes type 3)
ip link add vxlan10 type vxlan id 10 dstport 4789 local 1.1.1.2 nolearning
ip link set vxlan10 master br0
ip link set vxlan10 up

# Interface vers l'hôte, branchée dans le bridge
ip link set eth1 master br0
ip link set eth1 up
