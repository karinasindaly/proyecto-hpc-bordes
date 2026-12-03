#!/usr/bin/env bash
# Paso final (en tu laptop): calcula el costo y BORRA todos los recursos del examen en AWS:
# instancias (con sus discos), grupo de seguridad, tabla de rutas, internet gateway, subred, VPC y llave.
# No se puede deshacer. Antes trae los resultados: scripts/aws/traer-resultados.sh
# Pide escribir "hpc-bordes" para confirmar (o CONFIRMAR=hpc-bordes en el entorno).
# Evidencia: evidencias/99-costo.md y evidencias/99-recursos-borrados.txt
source "$(dirname "$0")/comun-aws.sh"
requiere_aws
EVID="$EXAMEN/evidencias"
mkdir -p "$EVID"

VPC="$(id_por_nombre vpc "vpc-$PROYECTO")"
IDS="$(aws ec2 describe-instances --filters "Name=tag:proyecto,Values=$PROYECTO" \
  "Name=instance-state-name,Values=pending,running,stopping,stopped" --query "Reservations[].Instances[].InstanceId" --output text)"

if [[ "$VPC" == "None" && -z "$IDS" ]]; then
  echo "No hay recursos del examen: nada que borrar."
else
  echo "== Costo aproximado =="
  CREADO="$(aws ec2 describe-vpcs --vpc-ids "$VPC" --query "Vpcs[0].Tags[?Key=='creado']|[0].Value" --output text 2>/dev/null || true)"
  PY="$(command -v python || command -v python3)"
  if [[ -n "$CREADO" && "$CREADO" != "None" ]]; then
    "$PY" "$(dirname "$0")/costo_aws.py" --tipo "$TIPO_WORKER" --instancias "$((1 + ${#WORKERS[@]}))" \
      --disco-gb "$DISCO_GB" --creado "$CREADO" --salida "$EVID/99-costo.md"
  fi

  echo
  echo "Recursos que se van a borrar:"
  aws ec2 describe-instances --filters "Name=tag:proyecto,Values=$PROYECTO" \
    --query "Reservations[].Instances[].{nombre:Tags[?Key=='Name']|[0].Value, id:InstanceId, estado:State.Name}" --output table
  echo "  VPC $VPC con su subred, internet gateway, tabla de rutas y grupo de seguridad; llave $PROYECTO"
  CONF="${CONFIRMAR:-}"
  [[ -z "$CONF" ]] && read -r -p "Escribe $PROYECTO para confirmar el borrado: " CONF
  if [[ "$CONF" != "$PROYECTO" ]]; then echo "No coincide. No se borró nada."; exit 1; fi

  if [[ -n "$IDS" ]]; then
    # shellcheck disable=SC2086
    aws ec2 terminate-instances --instance-ids $IDS >/dev/null
    echo "Terminando instancias $IDS ..."
    # shellcheck disable=SC2086
    aws ec2 wait instance-terminated --instance-ids $IDS
  fi
  if [[ "$VPC" != "None" ]]; then
    SG="$(id_por_nombre sg "sg-$PROYECTO")"
    [[ "$SG" != "None" ]] && aws ec2 delete-security-group --group-id "$SG"
    RTB="$(id_por_nombre rtb "rtb-$PROYECTO")"
    if [[ "$RTB" != "None" ]]; then
      for a in $(aws ec2 describe-route-tables --route-table-ids "$RTB" \
                   --query "RouteTables[0].Associations[].RouteTableAssociationId" --output text); do
        aws ec2 disassociate-route-table --association-id "$a"
      done
      aws ec2 delete-route-table --route-table-id "$RTB"
    fi
    IGW="$(id_por_nombre igw "igw-$PROYECTO")"
    if [[ "$IGW" != "None" ]]; then
      aws ec2 detach-internet-gateway --internet-gateway-id "$IGW" --vpc-id "$VPC"
      aws ec2 delete-internet-gateway --internet-gateway-id "$IGW"
    fi
    SUBRED="$(id_por_nombre subnet "subnet-$PROYECTO")"
    [[ "$SUBRED" != "None" ]] && aws ec2 delete-subnet --subnet-id "$SUBRED"
    aws ec2 delete-vpc --vpc-id "$VPC"
  fi
  aws ec2 delete-key-pair --key-name "$PROYECTO" >/dev/null 2>&1 || true
  echo "Recursos borrados."
fi

{
  echo "Verificación del borrado — $(date -u +%FT%TZ) — región $AWS_REGION"
  echo
  echo "\$ aws ec2 describe-instances --filters Name=tag:proyecto,Values=$PROYECTO  (solo deben quedar 'terminated')"
  aws ec2 describe-instances --filters "Name=tag:proyecto,Values=$PROYECTO" \
    --query "Reservations[].Instances[].{nombre:Tags[?Key=='Name']|[0].Value, estado:State.Name}" --output table
  echo
  echo "\$ aws ec2 describe-vpcs --filters Name=tag:proyecto,Values=$PROYECTO  (vacío = no queda nada)"
  aws ec2 describe-vpcs --filters "Name=tag:proyecto,Values=$PROYECTO" --query "Vpcs[].VpcId" --output table
  echo
  echo "\$ aws ec2 describe-volumes --filters Name=tag:proyecto,Values=$PROYECTO  (vacío = discos borrados)"
  aws ec2 describe-volumes --filters "Name=tag:proyecto,Values=$PROYECTO" --query "Volumes[].VolumeId" --output table
  echo
  echo "\$ aws ec2 describe-addresses  (IPs elásticas: vacío)"
  aws ec2 describe-addresses --query "Addresses[].PublicIp" --output table
} | tee "$EVID/99-recursos-borrados.txt"
