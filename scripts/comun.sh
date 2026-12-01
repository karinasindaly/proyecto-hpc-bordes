#!/usr/bin/env bash
# Funciones y variables compartidas por los scripts. No se ejecuta solo: se carga con "source".
set -euo pipefail

RAIZ="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DATOS_DIR="$RAIZ/datos"
RESULTADOS_DIR="$RAIZ/resultados"
CLUSTER="hpc-bordes"
IMAGEN="bordes:1.0"
export PYTHONUTF8=1 PYTHONIOENCODING=utf-8

# Python del host (para merge.py y analyze.py). En Windows/Git Bash se busca el de miniforge/conda.
if [[ -z "${PY:-}" ]]; then
  for base in "$HOME/miniforge3" "$HOME/anaconda3" "$HOME/miniconda3"; do
    if [[ -x "$base/python.exe" ]]; then   # conda en Windows: sus DLL deben estar en el PATH
      export PATH="$base:$base/Library/bin:$base/Scripts:$PATH"
      PY="$base/python.exe"; break
    fi
  done
fi
if [[ -z "${PY:-}" ]]; then
  for c in python3 python; do
    if command -v "$c" >/dev/null 2>&1 && "$c" -c "import sys" >/dev/null 2>&1; then PY="$c"; break; fi
  done
fi
PY="${PY:-python3}"

# Binarios locales (kind/kubectl descargados por scripts/instalar-herramientas.sh)
export PATH="$RAIZ/bin:$PATH"

if command -v cygpath >/dev/null 2>&1; then
  # Windows (Git Bash + Docker Desktop): rutas estilo C:/... y el pod corre como root
  ES_WINDOWS=1
  DATOS_DIR_HOST="$(cygpath -m "$DATOS_DIR")"
  export HOST_UID=0 HOST_GID=0
else
  ES_WINDOWS=0
  DATOS_DIR_HOST="$DATOS_DIR"
  export HOST_UID="$(id -u)" HOST_GID="$(id -g)"
fi

# Sustituye ${VAR} en una plantilla YAML (equivalente a envsubst, sin depender de gettext)
render() {
  "$PY" -c 'import os, sys; sys.stdout.write(os.path.expandvars(open(sys.argv[1], encoding="utf-8").read()))' "$1"
}

cargar_dataset() {
  if [[ ! -f "$DATOS_DIR/dataset.env" ]]; then
    echo "Falta datos/dataset.env. Corre primero: scripts/descargar-datos.sh div2k" >&2
    exit 1
  fi
  # shellcheck disable=SC1091
  source "$DATOS_DIR/dataset.env"
  export CARPETA NUM_FOTOS DATASET
}

# lanzar_job NOMBRE PARALELISMO COMPLETIONS ESTRATEGIA SAVE_EDGES FAIL_INDEX MAX_PHOTOS
# Aplica el Job, espera a que termine y deja en la variable T_SEGUNDOS el tiempo de pared
# (completionTime - startTime tomado del propio Job).
lanzar_job() {
  export JOB_NAME="$1" PARALLELISM="$2" COMPLETIONS="$3" STRATEGY="$4"
  export SAVE_EDGES="${5:-0}" FAIL_INDEX="${6:--1}" MAX_PHOTOS="${7:-0}"
  export CPU_REQUEST="${CPU_REQUEST:-500m}" CPU_LIMIT="${CPU_LIMIT:-1}"

  mkdir -p "$DATOS_DIR/salida/$JOB_NAME"
  kubectl delete job "$JOB_NAME" --ignore-not-found --wait=true >/dev/null

  render "$RAIZ/k8s/job-template.yaml" | kubectl apply -f - >/dev/null
  echo "  -> Job $JOB_NAME (p=$PARALLELISM, tareas=$COMPLETIONS, estrategia=$STRATEGY) lanzado"

  local estado=""
  while true; do
    estado="$(kubectl get job "$JOB_NAME" \
      -o jsonpath='{range .status.conditions[?(@.status=="True")]}{.type}{" "}{end}' 2>/dev/null || true)"
    [[ "$estado" == *Complete* || "$estado" == *Failed* ]] && break
    sleep 2
  done

  if [[ "$estado" == *Failed* ]]; then
    echo "  !! El Job $JOB_NAME falló. Revisa: kubectl describe job $JOB_NAME" >&2
    return 1
  fi

  T_SEGUNDOS="$(kubectl get job "$JOB_NAME" -o json | "$PY" -c '
import json, sys
from datetime import datetime
s = json.load(sys.stdin)["status"]
f = lambda x: datetime.strptime(x, "%Y-%m-%dT%H:%M:%SZ")
print(int((f(s["completionTime"]) - f(s["startTime"])).total_seconds()))')"
  echo "  <- Terminó en T = ${T_SEGUNDOS} s"
}
