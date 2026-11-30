#!/bin/bash
# Suite de validation Bronze / Argent / Or  (lit .env si présent)
# Windows : .\sdn test    -  Linux/macOS : bash sdn.sh test  ou  bash testsdn.sh
set -e
cd "$(dirname "$0")"

NODE1_OVERLAY_IP=10.0.0.1; NODE2_OVERLAY_IP=10.0.0.2; FW_PRIORITY=200; VXLAN_VNI=100
[ -f .env ] && { set -a; . ./.env; set +a; }
N1=$NODE1_OVERLAY_IP; N2=$NODE2_OVERLAY_IP

G='\033[0;32m'; R='\033[0;31m'; Y='\033[1;33m'; B='\033[1;34m'; N='\033[0m'
ok()   { echo -e "${G}[OK]${N}  $*"; }
ko()   { echo -e "${R}[KO]${N}  $*"; exit 1; }
info() { echo -e "${B}[..] ${N} $*"; }
hd()   { echo; echo -e "${Y}=== $* ===${N}"; }
fw()   { docker exec ryu-controller python /tools/fwctl.py "$@"; }
ping_ok() { docker exec node1 ping -c "${1:-3}" -W 2 "$N2" >/dev/null 2>&1; }

hd "PRÉLIMINAIRES"
docker info >/dev/null 2>&1 || ko "Docker pas démarré"
ok "Docker fonctionne"
for c in ryu-controller node1 node2; do
  state=$(docker inspect -f '{{.State.Running}}' "$c" 2>/dev/null || echo "missing")
  [ "$state" = "true" ] || ko "Conteneur $c absent (lancer : bash sdn.sh setup)"
done
ok "3 conteneurs en cours d'exécution"
fw flush >/dev/null   # partir d'un état propre

hd "NIVEAU BRONZE — Connectivité OVS ↔ Ryu"
info "Attente du handshake OpenFlow (jusqu'à 60 s)..."
for n in node1 node2; do
  for _ in $(seq 1 20); do docker exec "$n" ovs-vsctl show | grep -q "is_connected: true" && break; sleep 3; done
  docker exec "$n" ovs-vsctl show | grep -q "is_connected: true" && ok "$n connecté à Ryu" || ko "$n NON connecté"
done
DPIDS=$(fw switches) || ko "API REST Ryu non disponible"
echo "    $DPIDS"
echo "$DPIDS" | grep -q '\[1, 2\]' || ko "Les deux switches ne sont pas visibles via l'API REST"
ok "API REST Ryu opérationnelle"
echo -e "${G}>>> NIVEAU BRONZE VALIDÉ <<<${N}"

hd "NIVEAU ARGENT — Tunnel VXLAN (VNI $VXLAN_VNI)"
docker exec node1 ovs-vsctl show | grep -q vxlan0 || ko "vxlan0 absent sur node1"
docker exec node2 ovs-vsctl show | grep -q vxlan0 || ko "vxlan0 absent sur node2"
ok "Tunnel VXLAN attaché aux deux switches OVS"
info "Test de ping $N1 → $N2 à travers VXLAN..."
for _ in $(seq 1 5); do ping_ok 1 && break; sleep 3; done
ping_ok && ok "Ping node1 → node2 RÉUSSI à travers VXLAN" \
        || ko "Ping échoué — vérifier : docker exec node1 tcpdump -i eth0 -nn udp port 4789"
echo -e "${G}>>> NIVEAU ARGENT VALIDÉ <<<${N}"

hd "NIVEAU OR — Pare-feu SDN dynamique via API REST"
fw block icmp --src "$N1" --dst "$N2" --switch 1
sleep 2
if ping_ok; then ko "Le ping passe encore — la règle n'a pas pris effet"; fi
ok "Ping bloqué en temps réel"
info "Table de flux de node1 :"
docker exec node1 ovs-ofctl -O OpenFlow13 dump-flows br-int | grep "priority=$FW_PRIORITY" || ko "Règle DROP absente de la table OVS"
fw unblock icmp --src "$N1" --dst "$N2" --switch 1
sleep 2
ping_ok && ok "Règle retirée — le ping reprend" || ko "Le ping ne reprend pas après unblock"
echo -e "${G}>>> NIVEAU OR VALIDÉ <<<${N}"

hd "RÉCAPITULATIF"
echo -e "${G}✓${N} Bronze : OVS ↔ Ryu via OpenFlow 1.3"
echo -e "${G}✓${N} Argent : Tunnel VXLAN ($N1 ↔ $N2, VNI $VXLAN_VNI)"
echo -e "${G}✓${N} Or     : Firewall SDN dynamique via l'API REST (block → unblock)"
echo
echo -e "${B}Démo prête pour la soutenance.${N}"
