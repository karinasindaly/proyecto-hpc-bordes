#!/usr/bin/env bash
# Parte 2 (en el líder):
#   1. Comprueba que la imagen de GHCR es PÚBLICA (se consulta sin credenciales) y multi-plataforma.
#   2. Crea el PersistentVolume NFS y el PersistentVolumeClaim y espera a que el PVC quede Bound.
source "$(dirname "$0")/comun.sh"

REPO_IMG="${IMAGEN#ghcr.io/}"; REPO_IMG="${REPO_IMG%:*}"   # karinasindaly/bordes
ETIQUETA="${IMAGEN##*:}"                                   # 1.0

echo "== Imagen $IMAGEN =="
# Token anónimo: si el paquete no es público, GHCR responde 401/403 y aquí se detiene
TOKEN="$(curl -fsS "https://ghcr.io/token?scope=repository:$REPO_IMG:pull" | "$PY" -c 'import json,sys; print(json.load(sys.stdin)["token"])')" || {
  echo "!! No se pudo leer la imagen sin credenciales. ¿Ya la hiciste pública en GitHub → Packages?" >&2
  exit 1
}
{
  echo "Consulta anónima (sin login) al registro: la imagen es pública."
  echo "\$ curl https://ghcr.io/v2/$REPO_IMG/manifests/$ETIQUETA"
  curl -fsS -H "Authorization: Bearer $TOKEN" \
    -H "Accept: application/vnd.oci.image.index.v1+json, application/vnd.docker.distribution.manifest.list.v2+json" \
    "https://ghcr.io/v2/$REPO_IMG/manifests/$ETIQUETA" | "$PY" -c '
import json, sys
m = json.load(sys.stdin)
print("mediaType:", m.get("mediaType"))
for x in m.get("manifests", []):
    p = x.get("platform", {})
    so, arq = p.get("os"), p.get("architecture")
    if so == "unknown":
        continue   # manifiestos de atestación de buildx
    print("  plataforma %s/%s  digest %s...  %d bytes" % (so, arq, x["digest"][:19], x["size"]))'
} | tee "$EVID/04-imagen-ghcr.txt"

echo
echo "== PersistentVolume y PersistentVolumeClaim NFS =="
render "$EXAMEN/k8s/pv-pvc.yaml" | kubectl apply -f -
echo "Esperando a que el PVC quede Bound..."
until [[ "$(kubectl get pvc pvc-datos -o jsonpath='{.status.phase}')" == "Bound" ]]; do sleep 2; done
{
  echo "\$ kubectl get pv,pvc -o wide"
  kubectl get pv,pvc -o wide
  echo
  echo "\$ kubectl describe pv pv-datos-nfs"
  kubectl describe pv pv-datos-nfs
} | tee "$EVID/06-pv-pvc.txt"
