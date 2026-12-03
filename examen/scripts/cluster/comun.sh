#!/usr/bin/env bash
# Funciones compartidas por los scripts que corren EN LA VM LÍDER (donde está kubectl y el NFS).
# Es la versión para el clúster real de scripts/comun.sh del proyecto. No se ejecuta solo: "source".
set -euo pipefail

EXAMEN="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=../../config.env
source "$EXAMEN/config.env"
APP="$EXAMEN/../app"
RES="$EXAMEN/resultados"
EVID="$EXAMEN/evidencias"
DATOS_DIR="$NFS_DIR"                 # en el líder el NFS es un disco local: merge.py lo lee directo
PY="${PY:-python3}"
export KUBECONFIG="${KUBECONFIG:-$HOME/.kube/config}"
export IMAGEN IP_LIDER NFS_DIR
mkdir -p "$RES" "$EVID"

OPC_SSH=(-o StrictHostKeyChecking=accept-new -o ConnectTimeout=10 -o BatchMode=yes)

# Sustituye ${VAR} en una plantilla YAML
render() {
  "$PY" -c 'import os, sys; sys.stdout.write(os.path.expandvars(open(sys.argv[1], encoding="utf-8").read()))' "$1"
}

cargar_dataset() {
  if [[ ! -f "$DATOS_DIR/dataset.env" ]]; then
    echo "Falta $DATOS_DIR/dataset.env. Corre primero: scripts/cluster/01-descargar-datos-nfs.sh" >&2
    exit 1
  fi
  # shellcheck disable=SC1091
  source "$DATOS_DIR/dataset.env"
  export CARPETA NUM_FOTOS DATASET
}

# IP privada de un nodo por su nombre
ip_de_nodo() {
  kubectl get node "$1" -o jsonpath='{.status.addresses[?(@.type=="InternalIP")].address}'
}

# en_nodo NODO "comando"  ejecuta un comando en un nodo (en el líder, local; en los workers, por SSH)
en_nodo() {
  local nodo="$1"; shift
  if [[ "$nodo" == "$(hostname)" ]]; then
    bash -c "$*"
  else
    ssh "${OPC_SSH[@]}" "$USUARIO_VM@$(ip_de_nodo "$nodo")" "$*"
  fi
}

nodos() { kubectl get nodes -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}'; }

# Núcleos totales del clúster (suma de la capacidad de CPU de los nodos)
nucleos_totales() {
  kubectl get nodes -o jsonpath='{range .items[*]}{.status.capacity.cpu}{"\n"}{end}' | awk '{s+=$1} END {print s}'
}

# Estado terminal de un Job: Complete, Failed o vacío
estado_job() {
  local e
  e="$(kubectl get job "$1" -o jsonpath='{range .status.conditions[?(@.status=="True")]}{.type}{" "}{end}' 2>/dev/null || true)"
  if [[ "$e" == *Complete* || "$e" == *SuccessCriteriaMet* ]]; then echo Complete
  elif [[ "$e" == *Failed* || "$e" == *FailureTarget* ]]; then echo Failed
  fi
}

esperar_job() {
  local e=""
  while [[ -z "$e" ]]; do sleep 2; e="$(estado_job "$1")"; done
  echo "$e"
}

# Tiempo de pared del Job: completionTime - startTime (si aún no hay completionTime, se usa la hora actual)
t_job() {
  kubectl get job "$1" -o json | "$PY" -c '
import json, sys
from datetime import datetime, timezone
s = json.load(sys.stdin)["status"]
f = lambda x: datetime.strptime(x, "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=timezone.utc)
fin = f(s["completionTime"]) if s.get("completionTime") else datetime.now(timezone.utc)
print(int((fin - f(s["startTime"])).total_seconds()))'
}

# aplicar_job NOMBRE PARALELISMO COMPLETIONS ESTRATEGIA [SAVE_EDGES] [FAIL_INDEX] [MAX_PHOTOS]
# Solo crea el Job (no espera).
aplicar_job() {
  export JOB_NAME="$1" PARALLELISM="$2" COMPLETIONS="$3" STRATEGY="$4"
  export SAVE_EDGES="${5:-0}" FAIL_INDEX="${6:--1}" MAX_PHOTOS="${7:-0}"
  export CPU_REQUEST="${CPU_REQUEST:-500m}" CPU_LIMIT="${CPU_LIMIT:-1}"
  rm -rf "${DATOS_DIR:?}/salida/$JOB_NAME"
  mkdir -p "$DATOS_DIR/salida/$JOB_NAME"
  kubectl delete job "$JOB_NAME" --ignore-not-found --wait=true >/dev/null
  render "$EXAMEN/k8s/job-cluster.yaml" | kubectl apply -f - >/dev/null
  echo "  -> Job $JOB_NAME (p=$PARALLELISM, tareas=$COMPLETIONS, estrategia=$STRATEGY) lanzado"
}

# lanzar_job ...mismos argumentos...  Crea el Job, espera y deja T_SEGUNDOS con el tiempo de pared.
lanzar_job() {
  aplicar_job "$@"
  local e
  e="$(esperar_job "$JOB_NAME")"
  if [[ "$e" == Failed ]]; then
    echo "  !! El Job $JOB_NAME falló. Revisa: kubectl describe job $JOB_NAME" >&2
    return 1
  fi
  T_SEGUNDOS="$(t_job "$JOB_NAME")"
  echo "  <- Terminó en T = ${T_SEGUNDOS} s"
}

# Pods de un Job con su índice y su nodo
pods_job() {
  kubectl get pods -l job-run="$1" -o wide -L batch.kubernetes.io/job-completion-index
}

# arranque_en_nodo NODO NOMBRE_JOB
# Corre un pod de 1 foto fijado a NODO y escribe en ARRANQUE una línea: arranque_s descarga_s
#   arranque_s = inicio del contenedor - asignación del pod al nodo (PodScheduled)
#   descarga_s = lo que el kubelet reporta en el evento Pulled ("in 12.3s"), 0 si ya estaba
arranque_en_nodo() {
  export NODO="$1" JOB_NAME="$2"
  cargar_dataset
  rm -rf "${DATOS_DIR:?}/salida/$JOB_NAME"; mkdir -p "$DATOS_DIR/salida/$JOB_NAME"
  kubectl delete job "$JOB_NAME" --ignore-not-found --wait=true >/dev/null
  render "$EXAMEN/k8s/job-arranque.yaml" | kubectl apply -f - >/dev/null
  esperar_job "$JOB_NAME" >/dev/null
  local pod
  pod="$(kubectl get pods -l job-run="$JOB_NAME" -o jsonpath='{.items[0].metadata.name}')"
  ARRANQUE="$( { kubectl get pod "$pod" -o json; echo '@@@'; \
    kubectl get events --field-selector "involvedObject.name=$pod,reason=Pulled" -o json; } | "$PY" -c '
import json, re, sys
from datetime import datetime
pod_txt, ev_txt = sys.stdin.read().split("@@@")
pod, ev = json.loads(pod_txt), json.loads(ev_txt)
f = lambda x: datetime.strptime(x, "%Y-%m-%dT%H:%M:%SZ")
prog = next(c["lastTransitionTime"] for c in pod["status"]["conditions"] if c["type"] == "PodScheduled")
st = pod["status"]["containerStatuses"][0]["state"]
inicio = (st.get("terminated") or st.get("running"))["startedAt"]
descarga = 0.0
for e in ev.get("items", []):
    m = re.search(r" in (?:(\d+)m)?([0-9.]+)(ms|s)", e.get("message", ""))
    if m:
        descarga = 60 * int(m.group(1) or 0) + float(m.group(2)) / (1000 if m.group(3) == "ms" else 1)
print((f(inicio) - f(prog)).total_seconds(), round(descarga, 3))')"
  kubectl delete job "$JOB_NAME" --wait=true >/dev/null
}

# Se asegura de que todos los nodos ya tengan la imagen (para que el barrido no mida descargas)
precalentar_imagen() {
  local n
  for n in $(nodos); do
    arranque_en_nodo "$n" "precalentar-$n"
    echo "  imagen lista en $n (arranque ${ARRANQUE% *} s, descarga ${ARRANQUE#* } s)"
  done
}
