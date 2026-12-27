#!/bin/bash
# Firewall guard for Docker on a box that also forwards packets (Tailscale subnet router).
# Docker Engine before v28 lets LAN neighbours reach "127.0.0.1-only" published ports
# (packets addressed to 127.0.0.1 sent to this box's MAC) and reach containers directly by
# routing to the Docker bridge subnets. These rules close both paths. Idempotent.
set -euo pipefail
add() { local t=$1; shift; iptables -t "$t" -C "$@" 2>/dev/null || iptables -t "$t" -I "$@"; }

# 1. Packets for 127.0.0.0/8 that did not come from loopback are never legitimate.
add raw PREROUTING ! -i lo -d 127.0.0.0/8 -j DROP

# 2. Forwarded traffic into Docker bridges: only from the bridges themselves or replies.
#    (Created before docker.service starts; Docker keeps an existing DOCKER-USER chain.)
iptables -N DOCKER-USER 2>/dev/null || true
iptables -C FORWARD -j DOCKER-USER 2>/dev/null || iptables -I FORWARD -j DOCKER-USER
# Inserted in reverse order so they end up: established, bridges, drop.
add filter DOCKER-USER -o docker0 -j DROP
add filter DOCKER-USER -o br+ -j DROP
add filter DOCKER-USER -i docker0 -j RETURN
add filter DOCKER-USER -i br+ -j RETURN
add filter DOCKER-USER -m conntrack --ctstate RELATED,ESTABLISHED -j RETURN
echo "docker-guard: rules in place"
