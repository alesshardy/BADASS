#!/bin/sh
# router-mvachera-1 : VTEP de gauche - VXLAN statique (VNI 10)

# --- Underlay : IP sur l'interface reliée au switch ---
ip addr add 10.1.1.1/24 dev eth0
ip link set eth0 up

# --- Interface VXLAN : emballe les trames dans de l'UDP/IP ---
# id 10      : VNI (numéro du réseau virtuel)
# local      : mon IP dans l'underlay (source de l'enveloppe)
# remote     : IP de l'autre VTEP (mode statique : écrite à la main)
# dstport    : port UDP standard de VXLAN
# dev eth0   : interface de l'underlay à utiliser
ip link add vxlan10 type vxlan id 10 dstport 4789 local 10.1.1.1 remote 10.1.1.2 dev eth0
ip link set vxlan10 up

# --- Bridge : switch virtuel reliant l'hôte (eth1) et le tunnel (vxlan10) ---
ip link add br0 type bridge
ip link set br0 up
ip link set eth1 master br0
ip link set vxlan10 master br0
ip link set eth1 up
