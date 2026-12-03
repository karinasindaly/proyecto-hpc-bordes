#!/usr/bin/env bash
# Paso final (en tu laptop): calcula el costo y BORRA todos los recursos del examen en Azure.
# Borra el grupo de recursos completo (VMs, discos, IPs, red, NSG). No se puede deshacer.
# Antes de correrlo, trae los resultados: scripts/azure/traer-resultados.sh
# Deja evidencia en evidencias/99-costo.md y evidencias/99-recursos-borrados.txt
source "$(dirname "$0")/comun-azure.sh"
requiere_az
EVID="$EXAMEN/evidencias"
mkdir -p "$EVID"

if [[ "$(az group exists -n "$GRUPO")" != "true" ]]; then
  echo "El grupo $GRUPO no existe: no hay nada que borrar."
else
  echo "== Costo aproximado =="
  CREADO="$(az group show -n "$GRUPO" --query tags.creado -o tsv)"
  PY="$(command -v python || command -v python3)"   # en Windows, python3 puede ser el atajo de la Store
  "$PY" "$(dirname "$0")/costo.py" --region "$REGION" --lider "$TAM_LIDER" --worker "$TAM_WORKER" \
    --workers "${#WORKERS[@]}" --disco-gb "$DISCO_GB" --creado "$CREADO" --salida "$EVID/99-costo.md" \
    || echo "(No se pudo consultar la API de precios; revisa el costo en el portal.)"

  echo
  echo "Recursos que se van a borrar:"
  az resource list -g "$GRUPO" --query "[].{tipo:type, nombre:name}" -o table
  echo
  read -r -p "Escribe el nombre del grupo ($GRUPO) para confirmar el borrado: " CONF
  if [[ "$CONF" != "$GRUPO" ]]; then
    echo "No coincide. No se borró nada."
    exit 1
  fi
  az group delete -n "$GRUPO" --yes
fi

{
  echo "Verificación del borrado — $(date -u +%FT%TZ)"
  echo
  echo "\$ az group exists -n $GRUPO"
  az group exists -n "$GRUPO"
  echo
  echo "\$ az resource list --tag proyecto=hpc-bordes -o table   (vacío = no queda nada)"
  az resource list --tag proyecto=hpc-bordes -o table
  echo
  echo "\$ az vm list -o table   (todas las VMs de la suscripción)"
  az vm list -o table
} | tee "$EVID/99-recursos-borrados.txt"
