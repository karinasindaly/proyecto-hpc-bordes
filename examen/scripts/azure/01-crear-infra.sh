#!/usr/bin/env bash
# Paso 1 (en tu laptop): crea la infraestructura en Azure.
#   grupo de recursos -> red virtual 10.0.0.0/16 con subred 10.0.1.0/24
#   grupo de seguridad (NSG) en la subred:
#       22/TCP     SSH desde la IP pública de tu laptop y entre nodos
#       6443/TCP   API de Kubernetes (workers -> líder)
#       10250/TCP  kubelet (líder -> workers: logs, exec, métricas)
#       8472/UDP   VXLAN de flannel (red de pods entre nodos)
#       2049/TCP   NFS (workers -> líder)
#       5201/TCP   iperf3 (medición de red entre nodos)
#   3 VMs Ubuntu 24.04 con IP privada fija e IP pública (para SSH y para salir a internet)
source "$(dirname "$0")/comun-azure.sh"
requiere_az

# Llave SSH exclusiva del examen
if [[ ! -f "$LLAVE_SSH" ]]; then
  mkdir -p "$(dirname "$LLAVE_SSH")"
  ssh-keygen -t ed25519 -N "" -C "hpc-bordes" -f "$LLAVE_SSH"
fi

MI_IP="$(curl -s https://api.ipify.org)"
echo "Tu IP pública es $MI_IP (solo ella podrá entrar por SSH)."

echo "== Grupo de recursos $GRUPO en $REGION =="
az group create -n "$GRUPO" -l "$REGION" \
  --tags proyecto=hpc-bordes creado="$(date -u +%Y-%m-%dT%H:%M:%SZ)" -o none

echo "== Grupo de seguridad $NSG =="
az network nsg create -g "$GRUPO" -n "$NSG" -o none
regla() {  # regla NOMBRE PRIORIDAD PROTOCOLO PUERTO ORIGEN
  az network nsg rule create -g "$GRUPO" --nsg-name "$NSG" -n "$1" --priority "$2" \
    --direction Inbound --access Allow --protocol "$3" --destination-port-ranges "$4" \
    --source-address-prefixes "$5" --destination-address-prefixes "$PREFIJO_SUBNET" -o none
  echo "  regla $1: $3/$4 desde $5"
}
regla ssh-laptop       100 Tcp 22    "$MI_IP"
regla ssh-interno      110 Tcp 22    "$PREFIJO_SUBNET"   # el líder entra a los workers (prueba de arranque)
regla k8s-api          200 Tcp 6443  "$PREFIJO_SUBNET"
regla kubelet          210 Tcp 10250 "$PREFIJO_SUBNET"
regla flannel-vxlan    220 Udp 8472  "$PREFIJO_SUBNET"
regla nfs              230 Tcp 2049  "$PREFIJO_SUBNET"
regla iperf3           240 Tcp 5201  "$PREFIJO_SUBNET"

echo "== Red virtual $VNET / subred $SUBNET =="
az network vnet create -g "$GRUPO" -n "$VNET" --address-prefixes "$PREFIJO_VNET" \
  --subnet-name "$SUBNET" --subnet-prefixes "$PREFIJO_SUBNET" -o none
az network vnet subnet update -g "$GRUPO" --vnet-name "$VNET" -n "$SUBNET" \
  --network-security-group "$NSG" -o none

crear_vm() {  # crear_vm NOMBRE TAMAÑO IP_PRIVADA
  echo "== VM $1 ($2, $3) =="
  az vm create -g "$GRUPO" -n "$1" --computer-name "$1" \
    --image "$IMAGEN_SO" --size "$2" \
    --admin-username "$USUARIO_VM" --ssh-key-values "$LLAVE_SSH.pub" \
    --vnet-name "$VNET" --subnet "$SUBNET" --private-ip-address "$3" \
    --nsg "" --public-ip-sku Standard --public-ip-address "$1-ip" \
    --os-disk-size-gb "$DISCO_GB" --storage-sku "$TIPO_DISCO" \
    --tags proyecto=hpc-bordes -o none
}
crear_vm "$LIDER" "$TAM_LIDER" "$IP_LIDER"
for i in "${!WORKERS[@]}"; do
  crear_vm "${WORKERS[$i]}" "$TAM_WORKER" "${IPS_WORKERS[$i]}"
done

echo
echo "== Máquinas creadas =="
az vm list -g "$GRUPO" -d \
  --query "[].{nombre:name, tamano:hardwareProfile.vmSize, ip_privada:privateIps, ip_publica:publicIps, estado:powerState}" \
  -o table | tee "$EXAMEN/evidencias/01-vms-azure.txt"

echo
echo "Siguiente paso: scripts/azure/02-instalar-cluster.sh"
