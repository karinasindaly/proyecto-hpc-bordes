#!/usr/bin/env bash
# Paso 0 (en tu laptop): revisa la suscripción antes de crear nada.
#  - Qué suscripción está activa (debe ser "Azure for Students").
#  - Qué regiones permite la política de la suscripción.
#  - Cuánta cuota de vCPU te queda en la región de config.env y si alcanza para el clúster.
#  - Si los tamaños de VM elegidos están disponibles en esa región.
source "$(dirname "$0")/comun-azure.sh"
requiere_az

echo "== Suscripción activa =="
az account show --query "{nombre:name, id:id, oferta:user.type}" -o table

echo
echo "== Regiones permitidas por política (si sale vacío, no hay restricción de regiones) =="
az policy assignment list --query "[].parameters.listOfAllowedLocations.value" \
  -o tsv 2>/dev/null | tr '\t' '\n' | sed '/^$/d' | sort -u || true

echo
echo "== Cuota de vCPU en $REGION =="
az vm list-usage --location "$REGION" \
  --query "[?contains(name.value, 'cores') || contains(name.value, 'Cores')].{cuota:localName, usado:currentValue, limite:limit}" \
  -o table

vcpu() {  # vCPU de un tamaño de VM
  az vm list-sizes --location "$REGION" --query "[?name=='$1'].numberOfCores | [0]" -o tsv
}
V_LIDER="$(vcpu "$TAM_LIDER")"
V_WORKER="$(vcpu "$TAM_WORKER")"
if [[ -z "$V_LIDER" || -z "$V_WORKER" ]]; then
  echo "!! $TAM_LIDER o $TAM_WORKER no existe en $REGION. Cambia REGION o los tamaños en config.env." >&2
  exit 1
fi
NECESARIOS=$(( V_LIDER + V_WORKER * ${#WORKERS[@]} ))

read -r USADO LIMITE < <(az vm list-usage --location "$REGION" \
  --query "[?name.value=='cores'].[currentValue, limit] | [0]" -o tsv)
echo
echo "El clúster necesita $NECESARIOS vCPU ($TAM_LIDER=$V_LIDER + ${#WORKERS[@]} x $TAM_WORKER=$V_WORKER)."
echo "Disponibles en $REGION: $(( LIMITE - USADO )) de $LIMITE."
if (( LIMITE - USADO < NECESARIOS )); then
  echo "!! No alcanza la cuota. Usa tamaños más chicos o borra VMs que ya tengas en $REGION." >&2
  exit 1
fi

echo
echo "== Restricciones de los tamaños elegidos en $REGION (vacío = disponibles) =="
az vm list-skus --location "$REGION" --resource-type virtualMachines \
  --query "[?name=='$TAM_LIDER' || name=='$TAM_WORKER'].{tamano:name, restricciones:restrictions[].reasonCode | join(',', @)}" \
  -o table

echo
echo "Todo listo para: scripts/azure/01-crear-infra.sh"
