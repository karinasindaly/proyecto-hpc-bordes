#!/usr/bin/env bash
# Funciones compartidas por los scripts que corren EN TU LAPTOP (Git Bash, WSL o Linux) con Azure CLI.
# No se ejecuta solo: se carga con "source".
set -euo pipefail

EXAMEN="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=../../config.env
source "$EXAMEN/config.env"

# Git Bash en Windows convierte rutas tipo /srv/... en C:/Program Files/Git/srv/...; esto lo evita
export MSYS_NO_PATHCONV=1

TODOS=("$LIDER" "${WORKERS[@]}")
OPC_SSH=(-i "$LLAVE_SSH" -o StrictHostKeyChecking=accept-new -o ConnectTimeout=15 -o ServerAliveInterval=30)

requiere_az() {
  if ! command -v az >/dev/null 2>&1; then
    echo "Falta Azure CLI. Instálalo: https://learn.microsoft.com/cli/azure/install-azure-cli" >&2
    exit 1
  fi
  if ! az account show >/dev/null 2>&1; then
    echo "No has iniciado sesión. Corre: az login" >&2
    exit 1
  fi
}

# IP pública de una VM (para SSH desde tu laptop)
ip_publica() {
  az vm show -d -g "$GRUPO" -n "$1" --query publicIps -o tsv
}

# ssh_a VM "comando"   ejecuta un comando en la VM
ssh_a() {
  local vm="$1"; shift
  ssh "${OPC_SSH[@]}" "$USUARIO_VM@$(ip_publica "$vm")" "$@"
}

# scp_a VM archivo... destino   copia archivos a la VM
scp_a() {
  local vm="$1"; shift
  local destino="${*: -1}"
  local archivos=("${@:1:$#-1}")
  scp "${OPC_SSH[@]}" "${archivos[@]}" "$USUARIO_VM@$(ip_publica "$vm"):$destino"
}
