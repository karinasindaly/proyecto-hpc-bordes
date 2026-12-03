#!/usr/bin/env bash
# Paso 2 (en tu laptop): instala todo en las instancias EC2 por SSH y junta las evidencias de la Parte 1.
#   1. Copia config.env y scripts/nodos/ a cada VM.
#   2. Líder: NFS + k3s servidor + repositorio.
#   3. Workers: cliente NFS + k3s agente con el token del líder.
#   4. Copia la llave SSH al líder (para que entre a los workers en la prueba de arranque).
#   5. Evidencias: kubectl get nodes -o wide y montaje NFS manual desde un worker.
source "$(dirname "$0")/comun-aws.sh"
requiere_aws
cargar_ips
permitir_mis_ips
EVID="$EXAMEN/evidencias"
mkdir -p "$EVID"

esperar_ssh() {
  echo -n "Esperando SSH en $1 "
  until ssh_a "$1" true 2>/dev/null; do echo -n "."; sleep 5; done
  echo " ok"
  ssh_a "$1" "cloud-init status --wait >/dev/null 2>&1 || true"   # que termine el arranque (apt libre)
}

for vm in "${TODOS[@]}"; do
  esperar_ssh "$vm"
  ssh_a "$vm" "mkdir -p ~/examen-setup"
  scp_a "$vm" "$EXAMEN/config.env" "$EXAMEN"/scripts/nodos/*.sh "examen-setup/"
done

echo "== Líder =="
ssh_a "$LIDER" "bash ~/examen-setup/instalar-lider.sh ~/examen-setup/config.env"
TOKEN="$(ssh_a "$LIDER" "cat ~/k3s-token")"

for i in "${!WORKERS[@]}"; do
  echo "== ${WORKERS[$i]} =="
  ssh_a "${WORKERS[$i]}" "bash ~/examen-setup/instalar-worker.sh ~/examen-setup/config.env ${IPS_WORKERS[$i]} '$TOKEN'"
done

echo "== Llave SSH al líder (líder -> workers) =="
scp_a "$LIDER" "$LLAVE_SSH" ".ssh/id_ed25519"
ssh_a "$LIDER" "chmod 600 ~/.ssh/id_ed25519"

echo "== Esperando a que los ${#TODOS[@]} nodos estén Ready =="
ssh_a "$LIDER" "until [ \$(kubectl get nodes --no-headers 2>/dev/null | grep -c ' Ready') -ge ${#TODOS[@]} ]; do sleep 3; done"

{
  echo "\$ kubectl get nodes -o wide"
  ssh_a "$LIDER" "kubectl get nodes -o wide"
  echo
  echo "\$ kubectl describe nodes | grep -E 'Name:|cpu:|memory:'  (capacidad de cada nodo)"
  ssh_a "$LIDER" "kubectl describe nodes | grep -E '^Name:|^  cpu:|^  memory:'"
  echo
  echo "Hardware de cada máquina (para la tabla del README):"
  for vm in "${TODOS[@]}"; do
    echo "--- $vm ($(aws ec2 describe-instances --instance-ids "$(id_instancia "$vm")" --query "Reservations[0].Instances[0].InstanceType" --output text))"
    ssh_a "$vm" "lscpu | grep -E 'Model name|^CPU\(s\)'; free -h | grep Mem; . /etc/os-release; echo \"SO: \$PRETTY_NAME, kernel \$(uname -r)\""
  done
} | tee "$EVID/02-nodos.txt"

echo
echo "== Montaje NFS a mano desde ${WORKERS[0]} =="
ssh_a "${WORKERS[0]}" "bash ~/examen-setup/probar-montaje-nfs.sh $IP_LIDER $NFS_DIR" | tee "$EVID/03-montaje-nfs-manual.txt"

echo
echo "Clúster listo. Entra al líder con:"
echo "  ssh -i $LLAVE_SSH $USUARIO_VM@$(ip_publica "$LIDER")"
echo "y sigue con: cd ~/proyecto-hpc-bordes/examen && scripts/cluster/01-descargar-datos-nfs.sh"
