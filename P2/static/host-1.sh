#!/bin/sh
# host-mvachera-1 : machine de l'overlay (réseau virtuel 30.1.1.0/24)
# Pas de passerelle : host-2 est vu comme étant sur le même réseau local
ip addr add 30.1.1.1/24 dev eth0
ip link set eth0 up
