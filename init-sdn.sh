#!/bin/bash
set -e

# Paramètres (injectés par docker-compose depuis .env, valeurs par défaut sinon)
VXLAN_VNI=${VXLAN_VNI:-100}
VXLAN_PORT=${VXLAN_PORT:-4789}
OVERLAY_MTU=${OVERLAY_MTU:-1450}
OVERLAY_PREFIX=${OVERLAY_PREFIX:-24}

echo "======================================="
echo "=== Démarrage du noeud SDN OVS/VXLAN ==="
echo "======================================="

# =========================================================
# 1. Désactiver IPv6 (évite le spam multicast 33:33:xx)
# =========================================================
echo "[1/9] Désactivation IPv6..."

sysctl -w net.ipv6.conf.all.disable_ipv6=1 >/dev/null
sysctl -w net.ipv6.conf.default.disable_ipv6=1 >/dev/null
sysctl -w net.ipv6.conf.eth0.disable_ipv6=1 >/dev/null

# =========================================================
# 2. Préparer Open vSwitch
# =========================================================
echo "[2/9] Initialisation Open vSwitch..."

mkdir -p /var/run/openvswitch
mkdir -p /etc/openvswitch

# Création DB OVS si absente
if [ ! -f /etc/openvswitch/conf.db ]; then
    ovsdb-tool create \
        /etc/openvswitch/conf.db \
        /usr/share/openvswitch/vswitch.ovsschema
fi

# Lancer ovsdb-server
ovsdb-server \
    --remote=punix:/var/run/openvswitch/db.sock \
    --remote=db:Open_vSwitch,Open_vSwitch,manager_options \
    --pidfile \
    --detach \
    --log-file

sleep 2

# Init OVS
ovs-vsctl --no-wait init

# Lancer ovs-vswitchd
ovs-vswitchd \
    --pidfile \
    --detach \
    --log-file

sleep 3

# =========================================================
# 3. Nettoyage ancien bridge
# =========================================================
echo "[3/9] Nettoyage bridge précédent..."

ovs-vsctl --if-exists del-br br-int

# =========================================================
# 4. Création bridge OVS
# =========================================================
echo "[4/9] Création bridge br-int..."

# datapath_type=system (kernel OVS, par défaut) — NE PAS utiliser netdev (= DPDK uniquement)
ovs-vsctl add-br br-int

# IMPORTANT : éviter les boucles L2
ovs-vsctl set bridge br-int stp_enable=true

# OpenFlow 1.3
ovs-vsctl set bridge br-int protocols=OpenFlow13

# =========================================================
# 5. Définir DPID
# =========================================================
echo "[5/9] Configuration DPID..."

DPID=$(printf "%016d" "${NODE_ID}")

ovs-vsctl set bridge br-int other-config:datapath-id=${DPID}

echo ">>> DPID fixé : ${DPID}"

# =========================================================
# 6. Création interface VXLAN
# =========================================================
echo "[6/9] Création tunnel VXLAN..."

# Nettoyage ancienne interface
ip link del vxlan0 2>/dev/null || true

# Création VXLAN kernel
ip link add vxlan0 type vxlan \
    id ${VXLAN_VNI} \
    dstport ${VXLAN_PORT} \
    remote ${REMOTE_IP} \
    dev eth0

# MTU VXLAN
ip link set vxlan0 mtu ${OVERLAY_MTU}

# Activer interface
ip link set vxlan0 up

echo ">>> Tunnel VXLAN (VNI ${VXLAN_VNI}, UDP ${VXLAN_PORT}) créé vers ${REMOTE_IP}"

# =========================================================
# 7. Attacher VXLAN au bridge OVS
# =========================================================
echo "[7/9] Attachement VXLAN au bridge..."

ovs-vsctl --may-exist add-port br-int vxlan0

# =========================================================
# 8. Configurer IP virtuelle SDN
# =========================================================
echo "[8/9] Configuration IP virtuelle..."

ip addr flush dev br-int || true
ip addr add ${LOCAL_IP}/${OVERLAY_PREFIX} dev br-int

ip link set br-int mtu ${OVERLAY_MTU}
ip link set br-int up

echo ">>> IP SDN : ${LOCAL_IP}/${OVERLAY_PREFIX}"

# =========================================================
# 9. Connexion au contrôleur Ryu
# =========================================================
echo "[9/9] Connexion au contrôleur Ryu..."

ovs-vsctl set-controller br-int tcp:${CONTROLLER_IP}:6653

# Mode sécurisé
ovs-vsctl set-fail-mode br-int secure

sleep 2

echo
echo "======================================="
echo "=== Configuration SDN terminée ========"
echo "======================================="

echo "DPID        : ${DPID}"
echo "LOCAL_IP    : ${LOCAL_IP}"
echo "REMOTE_IP   : ${REMOTE_IP}"
echo "VXLAN       : VNI ${VXLAN_VNI}, UDP ${VXLAN_PORT}, MTU ${OVERLAY_MTU}"
echo "CONTROLLER  : ${CONTROLLER_IP}:6653"

echo
echo "=== Etat OVS ==="
ovs-vsctl show

echo
echo "=== Vérification contrôleur ==="
ovs-vsctl get-controller br-int

echo
echo "=== Interfaces réseau ==="
ip addr show br-int
ip addr show vxlan0

echo
echo "=== Noeud prêt ==="

# Garder le container vivant
tail -f /dev/null
