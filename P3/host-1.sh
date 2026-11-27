#!/bin/sh
# host-mvachera-1 : réseau virtuel 20.1.1.0/24 (VNI 10), pas de passerelle
ip addr add 20.1.1.1/24 dev eth0
ip link set eth0 up
