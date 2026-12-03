#!/usr/bin/env bash
# Corre EN CADA VM WORKER (lo lanza scripts/azure/02-instalar-cluster.sh por SSH).
# Uso: bash instalar-worker.sh <ruta/config.env> <IP_PRIVADA_DE_ESTE_WORKER> <TOKEN>
#   1. Cliente NFS (sin él, el kubelet no puede montar el PersistentVolume NFS).
#   2. k3s en modo agente, unido al líder con su token.
set -euo pipefail
# shellcheck source=../../config.env
source "$1"
# Interfaz de la red privada (eth0 en Azure, ens5 en AWS): la de la ruta por defecto
IFACE="$(ip route show default | awk '{print $5; exit}')"
MI_IP="$2"
TOKEN="$3"

echo "== [$(hostname)] Paquetes =="
sudo apt-get update -qq
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -qq nfs-common iperf3 sysstat >/dev/null

echo "== [$(hostname)] k3s agente -> https://$IP_LIDER:6443 =="
if ! command -v k3s >/dev/null 2>&1; then
  curl -sfL https://get.k3s.io | INSTALL_K3S_VERSION="$K3S_VERSION" \
    K3S_URL="https://$IP_LIDER:6443" K3S_TOKEN="$TOKEN" \
    INSTALL_K3S_EXEC="agent --node-ip $MI_IP --flannel-iface $IFACE" sh -
fi
sudo systemctl is-active k3s-agent
echo "Worker $(hostname) unido."
