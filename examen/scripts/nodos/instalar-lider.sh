#!/usr/bin/env bash
# Corre EN LA VM LÍDER (lo lanza scripts/azure/02-instalar-cluster.sh por SSH).
# Uso: bash instalar-lider.sh <ruta/config.env>
#   1. Paquetes: servidor NFS, Python con numpy/pillow/matplotlib (para merge.py y el análisis), iperf3.
#   2. Servidor NFS que comparte /srv/datos (entrada/ = fotos, salida/ = resultados) con la subred.
#   3. k3s en modo servidor (control-plane). También es nodo de trabajo: corre pods.
#   4. Clona el repositorio para correr los experimentos desde aquí.
set -euo pipefail
# shellcheck source=../../config.env
source "${1:-$HOME/examen-setup/config.env}"
# Interfaz de la red privada (eth0 en Azure, ens5 en AWS): la de la ruta por defecto
IFACE="$(ip route show default | awk '{print $5; exit}')"

echo "== [$(hostname)] Paquetes =="
sudo apt-get update -qq
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -qq \
  nfs-kernel-server python3-numpy python3-pil python3-matplotlib iperf3 git curl unzip sysstat >/dev/null

echo "== [$(hostname)] Servidor NFS en $NFS_DIR =="
sudo mkdir -p "$NFS_DIR/entrada" "$NFS_DIR/salida"
# Todo el contenido es del uid/gid 1000 (azureuser); los pods corren con ese mismo uid
sudo chown -R 1000:1000 "$NFS_DIR"
# all_squash + anonuid: cualquier cliente escribe como uid 1000, así nunca hay problemas de permisos
LINEA="$NFS_DIR $PREFIJO_SUBNET(rw,sync,no_subtree_check,all_squash,anonuid=1000,anongid=1000)"
sudo sed -i "\#^$NFS_DIR #d" /etc/exports
echo "$LINEA" | sudo tee -a /etc/exports >/dev/null
sudo exportfs -ra
sudo systemctl enable --now nfs-kernel-server >/dev/null
sudo exportfs -v

echo "== [$(hostname)] k3s servidor =="
if ! command -v k3s >/dev/null 2>&1; then
  # --node-ip: anuncia la IP privada (la red entre nodos es la subred de Azure)
  # --flannel-iface: la VXLAN de flannel va por la interfaz de la red privada
  # --write-kubeconfig-mode 644: kubectl sin sudo
  # --disable traefik/servicelb: no se necesitan para un Job y liberan CPU/RAM del líder
  curl -sfL https://get.k3s.io | INSTALL_K3S_VERSION="$K3S_VERSION" INSTALL_K3S_EXEC="server \
    --node-ip $IP_LIDER --flannel-iface $IFACE --write-kubeconfig-mode 644 \
    --disable traefik --disable servicelb" sh -
fi

mkdir -p "$HOME/.kube"
cp /etc/rancher/k3s/k3s.yaml "$HOME/.kube/config"
grep -q KUBECONFIG "$HOME/.bashrc" || echo 'export KUBECONFIG=$HOME/.kube/config' >> "$HOME/.bashrc"
export KUBECONFIG="$HOME/.kube/config"

echo "Esperando a que el líder esté Ready..."
until kubectl get node "$(hostname)" 2>/dev/null | grep -q " Ready"; do sleep 3; done
kubectl get nodes -o wide

sudo cat /var/lib/rancher/k3s/server/node-token > "$HOME/k3s-token"
chmod 600 "$HOME/k3s-token"

echo "== [$(hostname)] Repositorio =="
if [[ ! -d "$HOME/proyecto-hpc-bordes/.git" ]]; then
  git clone -b "$REPO_RAMA" "$REPO_URL" "$HOME/proyecto-hpc-bordes"
else
  git -C "$HOME/proyecto-hpc-bordes" pull --ff-only
fi
echo "Líder listo."
