#!/bin/bash
set -e

G='\033[0;32m'; R='\033[0;31m'; Y='\033[1;33m'; B='\033[1;34m'; N='\033[0m'
ok()   { echo -e "${G}[OK]${N}  $*"; }
ko()   { echo -e "${R}[KO]${N}  $*"; exit 1; }
info() { echo -e "${B}[..] ${N} $*"; }
hd()   { echo; echo -e "${Y}=== $* ===${N}"; }

hd "PRÉLIMINAIRES"
docker info >/dev/null 2>&1 || ko "Docker pas démarré"
ok "Docker fonctionne"
for c in ryu-controller node1 node2; do
  state=$(docker inspect -f '{{.State.Running}}' "$c" 2>/dev/null || echo "missing")
  [ "$state" = "true" ] || ko "Conteneur $c absent"
done
ok "3 conteneurs en cours d'exécution"

hd "NIVEAU BRONZE — Connectivité OVS ↔️ Ryu"
info "Attente du handshake OpenFlow (15 s)..."
sleep 15
for n in node1 node2; do
  docker exec "$n" ovs-vsctl show | grep -q "is_connected: true" \
    && ok "$n connecté à Ryu" || ko "$n NON connecté"
done

info "Attente API REST Ryu (jusqu'à 30 s)..."
for i in $(seq 1 30); do
  DPIDS=$(curl -fs http://localhost:8080/stats/switches 2>/dev/null) && break
  sleep 1
done
[ -n "$DPIDS" ] || ko "API REST Ryu non disponible après 30 s"
echo "    DPIDs détectés : $DPIDS"
ok "API REST Ryu opérationnelle"
echo -e "${G}>>> NIVEAU BRONZE VALIDÉ <<<${N}"

hd "NIVEAU ARGENT — Tunnel VXLAN"
info "Vérification du tunnel VXLAN (créé par init-sdn.sh)..."
docker exec node1 ovs-vsctl show | grep -q vxlan0 || ko "vxlan0 absent sur node1"
docker exec node2 ovs-vsctl show | grep -q vxlan0 || ko "vxlan0 absent sur node2"
ok "Tunnel VXLAN attaché aux deux switches OVS"

info "Test de ping à travers VXLAN..."
sleep 3
if docker exec node1 ping -c 3 -W 2 10.0.0.2 >/dev/null 2>&1; then
  ok "Ping node1 → node2 RÉUSSI à travers VXLAN"
  echo -e "${G}>>> NIVEAU ARGENT VALIDÉ <<<${N}"
else
  ko "Ping échoué — vérifier 'docker exec node1 tcpdump -i eth0 -nn udp port 4789'"
fi

hd "NIVEAU OR — Pare-feu SDN dynamique via API REST"
info "Sanity check : ping AVANT la règle DROP..."
docker exec node1 ping -c 2 -W 2 10.0.0.2 >/dev/null 2>&1 || ko "Ping cassé"
ok "Ping fonctionne avant la règle"

info "Installation d'un flux DROP ICMP via ofctl_rest..."
docker exec ryu-controller curl -s -X POST -H "Content-Type: application/json" -d '{"dpid":1,"priority":200,"match":{"dl_type":2048,"nw_src":"10.0.0.1","nw_dst":"10.0.0.2","nw_proto":1},"actions":[]}' http://localhost:8080/stats/flowentry/add >/dev/null
ok "Règle DROP ICMP installée sur DPID 1 (priority 200)"

info "Test : le ping doit MAINTENANT échouer..."
sleep 2
if docker exec node1 ping -c 3 -W 2 10.0.0.2 >/dev/null 2>&1; then
  ko "Le ping passe encore — la règle n'a pas pris effet"
else
  ok "Ping bloqué — pare-feu SDN OPÉRATIONNEL"
fi

info "Flux OpenFlow installés sur node1 :"
docker exec node1 ovs-ofctl -O OpenFlow13 dump-flows br-int

echo
echo -e "${Y}>>> Pour rétablir le ping :${N}"
echo '    docker exec ryu-controller curl -s -X POST -H "Content-Type: application/json" -d '"'"'{"dpid":1,"priority":200,"match":{"dl_type":2048,"nw_src":"10.0.0.1","nw_dst":"10.0.0.2","nw_proto":1}}'"'"' http://localhost:8080/stats/flowentry/delete_strict'
echo
echo -e "${Y}>>> Ou : bash scripts/linux/firewall.sh unblock  (Windows : scripts\\windows\\demo-firewall.bat)${N}"

hd "RÉCAPITULATIF"
echo -e "${G}✓${N} Bronze : OVS ↔️ Ryu via OpenFlow"
echo -e "${G}✓${N} Argent : Tunnel VXLAN kernel (10.0.0.1 ↔️ 10.0.0.2 sur 172.33.0.0/24)"
echo -e "${G}✓${N} Or     : Firewall SDN dynamique via API REST ofctl_rest"
echo
echo -e "${B}Démo prête pour la soutenance.${N}"
