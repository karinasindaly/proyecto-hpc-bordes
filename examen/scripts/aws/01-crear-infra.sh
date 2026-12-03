#!/usr/bin/env bash
# Paso 1 (en tu laptop): crea la infraestructura en AWS.
#   VPC 10.0.0.0/16 con subred pública 10.0.1.0/24, internet gateway y tabla de rutas
#   grupo de seguridad (equivalente al NSG/firewall):
#       22/TCP     SSH desde la IP pública de tu laptop y entre nodos
#       6443/TCP   API de Kubernetes (workers -> líder)
#       10250/TCP  kubelet (líder -> workers: logs, exec, métricas)
#       8472/UDP   VXLAN de flannel (red de pods entre nodos)
#       2049/TCP   NFS (workers -> líder)
#       5201/TCP   iperf3 (medición de red) e ICMP (ping) dentro de la subred
#   3 instancias Ubuntu 24.04 (t3.medium) con IP privada fija e IP pública (SSH y salida a internet)
# Es idempotente: si algo ya existe, lo reutiliza.
source "$(dirname "$0")/comun-aws.sh"
requiere_aws
EVID="$EXAMEN/evidencias"
mkdir -p "$EVID"
TAGS() { echo "ResourceType=$1,Tags=[{Key=Name,Value=$2},{Key=proyecto,Value=$PROYECTO}]"; }

echo "== Cuenta: $(aws sts get-caller-identity --query Arn --output text) · región $AWS_REGION =="

# ---------- Llave SSH (la genera AWS y se guarda solo en tu laptop) ----------
if [[ ! -f "$LLAVE_SSH" ]]; then
  aws ec2 delete-key-pair --key-name "$PROYECTO" >/dev/null 2>&1 || true
  mkdir -p "$(dirname "$LLAVE_SSH")"
  aws ec2 create-key-pair --key-name "$PROYECTO" --key-type ed25519 \
    --tag-specifications "$(TAGS key-pair "$PROYECTO")" --query KeyMaterial --output text > "$LLAVE_SSH"
  chmod 600 "$LLAVE_SSH"
  echo "Llave SSH creada en $LLAVE_SSH"
fi

# ---------- Red ----------
VPC="$(id_por_nombre vpc "vpc-$PROYECTO")"
if [[ "$VPC" == "None" ]]; then
  VPC="$(aws ec2 create-vpc --cidr-block "$PREFIJO_VNET" --tag-specifications "$(TAGS vpc "vpc-$PROYECTO")" \
    --query Vpc.VpcId --output text)"
  aws ec2 create-tags --resources "$VPC" --tags "Key=creado,Value=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  aws ec2 modify-vpc-attribute --vpc-id "$VPC" --enable-dns-hostnames '{"Value":true}'
fi
echo "VPC $VPC ($PREFIJO_VNET)"

SUBRED="$(id_por_nombre subnet "subnet-$PROYECTO")"
if [[ "$SUBRED" == "None" ]]; then
  SUBRED="$(aws ec2 create-subnet --vpc-id "$VPC" --cidr-block "$PREFIJO_SUBNET" --availability-zone "$AWS_ZONA" \
    --tag-specifications "$(TAGS subnet "subnet-$PROYECTO")" --query Subnet.SubnetId --output text)"
  aws ec2 modify-subnet-attribute --subnet-id "$SUBRED" --map-public-ip-on-launch
fi
echo "Subred $SUBRED ($PREFIJO_SUBNET, $AWS_ZONA)"

IGW="$(id_por_nombre igw "igw-$PROYECTO")"
if [[ "$IGW" == "None" ]]; then
  IGW="$(aws ec2 create-internet-gateway --tag-specifications "$(TAGS internet-gateway "igw-$PROYECTO")" \
    --query InternetGateway.InternetGatewayId --output text)"
  aws ec2 attach-internet-gateway --internet-gateway-id "$IGW" --vpc-id "$VPC"
fi
RTB="$(id_por_nombre rtb "rtb-$PROYECTO")"
if [[ "$RTB" == "None" ]]; then
  RTB="$(aws ec2 create-route-table --vpc-id "$VPC" --tag-specifications "$(TAGS route-table "rtb-$PROYECTO")" \
    --query RouteTable.RouteTableId --output text)"
  aws ec2 create-route --route-table-id "$RTB" --destination-cidr-block 0.0.0.0/0 --gateway-id "$IGW" >/dev/null
  aws ec2 associate-route-table --route-table-id "$RTB" --subnet-id "$SUBRED" >/dev/null
fi
echo "Internet gateway $IGW, tabla de rutas $RTB (0.0.0.0/0 -> IGW)"

# ---------- Grupo de seguridad ----------
MI_IP="$(curl -s https://checkip.amazonaws.com | tr -d '[:space:]')"
SG="$(id_por_nombre sg "sg-$PROYECTO")"
if [[ "$SG" == "None" ]]; then
  SG="$(aws ec2 create-security-group --group-name "$PROYECTO-sg" --description "Cluster k3s del examen HPC" \
    --vpc-id "$VPC" --tag-specifications "$(TAGS security-group "sg-$PROYECTO")" --query GroupId --output text)"
  regla() {  # regla PROTOCOLO PUERTO ORIGEN DESCRIPCION
    aws ec2 authorize-security-group-ingress --group-id "$SG" \
      --ip-permissions "IpProtocol=$1,FromPort=$2,ToPort=$2,IpRanges=[{CidrIp=$3,Description=$4}]" >/dev/null
    echo "  regla $1/$2 desde $3 ($4)"
  }
  regla tcp 22    "$MI_IP/32"       ssh-laptop
  regla tcp 22    "$PREFIJO_SUBNET" ssh-interno
  regla tcp 6443  "$PREFIJO_SUBNET" k8s-api
  regla tcp 10250 "$PREFIJO_SUBNET" kubelet
  regla udp 8472  "$PREFIJO_SUBNET" flannel-vxlan
  regla tcp 2049  "$PREFIJO_SUBNET" nfs
  regla tcp 5201  "$PREFIJO_SUBNET" iperf3
  aws ec2 authorize-security-group-ingress --group-id "$SG" \
    --ip-permissions "IpProtocol=icmp,FromPort=-1,ToPort=-1,IpRanges=[{CidrIp=$PREFIJO_SUBNET,Description=ping}]" >/dev/null
  echo "  regla icmp desde $PREFIJO_SUBNET (ping)"
else
  # Si cambió tu IP pública (otra red), agrega la nueva para SSH
  aws ec2 authorize-security-group-ingress --group-id "$SG" \
    --ip-permissions "IpProtocol=tcp,FromPort=22,ToPort=22,IpRanges=[{CidrIp=$MI_IP/32,Description=ssh-laptop}]" \
    >/dev/null 2>&1 || true
fi
echo "Grupo de seguridad $SG (SSH desde $MI_IP)"

# ---------- Instancias ----------
AMI="$(aws ssm get-parameter --name /aws/service/canonical/ubuntu/server/24.04/stable/current/amd64/hvm/ebs-gp3/ami-id \
  --query Parameter.Value --output text 2>/dev/null || true)"
if [[ -z "$AMI" || "$AMI" == "None" ]]; then
  AMI="$(aws ec2 describe-images --owners 099720109477 \
    --filters "Name=name,Values=ubuntu/images/hvm-ssd-gp3/ubuntu-noble-24.04-amd64-server-*" "Name=state,Values=available" \
    --query "sort_by(Images, &CreationDate)[-1].ImageId" --output text)"
fi
echo "AMI Ubuntu 24.04: $AMI"

crear_vm() {  # crear_vm NOMBRE TIPO IP_PRIVADA
  if [[ "$(id_instancia "$1")" != "None" ]]; then
    echo "== $1 ya existe =="; aws ec2 start-instances --instance-ids "$(id_instancia "$1")" >/dev/null; return
  fi
  echo "== Instancia $1 ($2, $3) =="
  # cloud-init: el hostname debe ser distinto en cada nodo (es el nombre del nodo en Kubernetes)
  local datos="#cloud-config
hostname: $1
preserve_hostname: false
manage_etc_hosts: true"
  aws ec2 run-instances --image-id "$AMI" --instance-type "$2" --key-name "$PROYECTO" \
    --subnet-id "$SUBRED" --private-ip-address "$3" --security-group-ids "$SG" \
    --block-device-mappings "[{\"DeviceName\":\"/dev/sda1\",\"Ebs\":{\"VolumeSize\":$DISCO_GB,\"VolumeType\":\"gp3\",\"DeleteOnTermination\":true}}]" \
    --user-data "$datos" \
    --tag-specifications "$(TAGS instance "$1")" "$(TAGS volume "$1-disco")" \
    --query "Instances[0].InstanceId" --output text
}
crear_vm "$LIDER" "$TIPO_LIDER" "$IP_LIDER"
for i in "${!WORKERS[@]}"; do
  crear_vm "${WORKERS[$i]}" "$TIPO_WORKER" "${IPS_WORKERS[$i]}"
done

echo "Esperando a que las 3 instancias estén running..."
IDS=()
for vm in "${TODOS[@]}"; do IDS+=("$(id_instancia "$vm")"); done
aws ec2 wait instance-running --instance-ids "${IDS[@]}"

echo
echo "== Máquinas creadas =="
aws ec2 describe-instances --instance-ids "${IDS[@]}" \
  --query "Reservations[].Instances[].{nombre:Tags[?Key=='Name']|[0].Value, tipo:InstanceType, zona:Placement.AvailabilityZone, ip_privada:PrivateIpAddress, ip_publica:PublicIpAddress, estado:State.Name}" \
  --output table | tee "$EVID/01-vms-aws.txt"
{
  echo
  echo "Grupo de seguridad $SG:"
  aws ec2 describe-security-groups --group-ids "$SG" \
    --query "SecurityGroups[0].IpPermissions[].{protocolo:IpProtocol, desde:FromPort, hasta:ToPort, origen:IpRanges[0].CidrIp, para:IpRanges[0].Description}" \
    --output table
} | sed "s/$MI_IP/<IP de la laptop>/g" | tee -a "$EVID/01-vms-aws.txt"

echo
echo "Siguiente paso: scripts/aws/02-instalar-cluster.sh"
