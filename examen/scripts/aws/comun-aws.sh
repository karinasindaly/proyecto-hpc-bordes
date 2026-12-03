#!/usr/bin/env bash
# Funciones compartidas por los scripts que corren EN TU LAPTOP (Git Bash, WSL o Linux) con AWS CLI.
# No se ejecuta solo: se carga con "source".
set -euo pipefail

EXAMEN="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=../../config.env
source "$EXAMEN/config.env"
export MSYS_NO_PATHCONV=1          # Git Bash: no convertir rutas tipo /srv/... a C:/...
export AWS_DEFAULT_REGION="$AWS_REGION" AWS_PAGER=""

TODOS=("$LIDER" "${WORKERS[@]}")
OPC_SSH=(-i "$LLAVE_SSH" -o StrictHostKeyChecking=accept-new -o ConnectTimeout=15 -o ConnectionAttempts=4 -o ServerAliveInterval=30)

# AWS CLI: el comando "aws" si existe; si no, el módulo de Python (pip install awscli).
# En Windows se quitan los \r de la salida para que las variables no queden con basura.
if ! command -v aws >/dev/null 2>&1; then
  PY_AWS="$(command -v python || command -v python3)"
  aws() { "$PY_AWS" -m awscli "$@" | tr -d '\r'; return "${PIPESTATUS[0]}"; }
fi

# Credenciales de AWS Academy (Learner Lab): si pegaste el bloque [default] en
# examen/credenciales-aws.txt, se copia a ~/.aws/credentials (ese .txt NO se sube a git).
if [[ -f "$EXAMEN/credenciales-aws.txt" ]]; then
  mkdir -p "$HOME/.aws"
  tr -d '\r' < "$EXAMEN/credenciales-aws.txt" > "$HOME/.aws/credentials"
  chmod 600 "$HOME/.aws/credentials"
fi

requiere_aws() {
  if ! aws sts get-caller-identity --query Account --output text >/dev/null 2>&1; then
    echo "AWS CLI no tiene credenciales válidas." >&2
    echo "Learner Lab: Start Lab -> AWS Details -> Show y pega el bloque en examen/credenciales-aws.txt" >&2
    echo "(las credenciales del lab caducan cada sesión: vuelve a pegarlas si reiniciaste el lab)" >&2
    exit 1
  fi
}

# Id de la instancia (no terminada) con ese nombre
id_instancia() {
  aws ec2 describe-instances \
    --filters "Name=tag:Name,Values=$1" "Name=tag:proyecto,Values=$PROYECTO" \
              "Name=instance-state-name,Values=pending,running,stopping,stopped" \
    --query "Reservations[0].Instances[0].InstanceId" --output text
}

# IPs públicas en caché (cada consulta a AWS tarda; se llenan una vez con cargar_ips)
declare -A IPPUB=()
cargar_ips() {
  local nombre ip
  while read -r nombre ip; do IPPUB[$nombre]="$ip"; done < <(aws ec2 describe-instances \
    --filters "Name=tag:proyecto,Values=$PROYECTO" "Name=instance-state-name,Values=running" \
    --query "Reservations[].Instances[].[Tags[?Key=='Name']|[0].Value, PublicIpAddress]" --output text)
}
ip_publica() {
  if [[ -n "${IPPUB[$1]:-}" ]]; then echo "${IPPUB[$1]}"; return; fi
  aws ec2 describe-instances --instance-ids "$(id_instancia "$1")" \
    --query "Reservations[0].Instances[0].PublicIpAddress" --output text
}

ssh_a() {
  local vm="$1"; shift
  ssh "${OPC_SSH[@]}" "$USUARIO_VM@$(ip_publica "$vm")" "$@"
}

scp_a() {
  local vm="$1"; shift
  local destino="${*: -1}"
  local archivos=("${@:1:$#-1}")
  scp "${OPC_SSH[@]}" "${archivos[@]}" "$USUARIO_VM@$(ip_publica "$vm"):$destino"
}

# Id de un recurso de red por su etiqueta Name (vpc, subnet, security-group, internet-gateway, route-table)
id_por_nombre() {  # id_por_nombre TIPO NOMBRE
  local tipo="$1" nombre="$2"
  case "$tipo" in
    vpc)    aws ec2 describe-vpcs --filters "Name=tag:Name,Values=$nombre" --query "Vpcs[0].VpcId" --output text ;;
    subnet) aws ec2 describe-subnets --filters "Name=tag:Name,Values=$nombre" --query "Subnets[0].SubnetId" --output text ;;
    sg)     aws ec2 describe-security-groups --filters "Name=tag:Name,Values=$nombre" --query "SecurityGroups[0].GroupId" --output text ;;
    igw)    aws ec2 describe-internet-gateways --filters "Name=tag:Name,Values=$nombre" --query "InternetGateways[0].InternetGatewayId" --output text ;;
    rtb)    aws ec2 describe-route-tables --filters "Name=tag:Name,Values=$nombre" --query "RouteTables[0].RouteTableId" --output text ;;
  esac
}

# Algunas redes (como datos móviles o ciertos proveedores) salen a internet por varias IPs públicas que
# cambian. Esta función consulta varias veces la IP de salida y permite SSH solo desde cada una (/32).
permitir_mis_ips() {
  local sg ip
  sg="$(id_por_nombre sg "sg-$PROYECTO")"
  [[ "$sg" == "None" ]] && return
  for ip in $(for _ in 1 2 3 4 5 6 7 8; do curl -s https://checkip.amazonaws.com; done | tr -d '\r' | sort -u); do
    aws ec2 authorize-security-group-ingress --group-id "$sg" \
      --ip-permissions "IpProtocol=tcp,FromPort=22,ToPort=22,IpRanges=[{CidrIp=$ip/32,Description=ssh-laptop}]" \
      >/dev/null 2>&1 && echo "  SSH permitido desde $ip"
  done
  return 0
}
