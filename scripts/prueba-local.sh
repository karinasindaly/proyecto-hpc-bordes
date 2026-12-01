#!/usr/bin/env bash
# Fase 1: prueba sin Kubernetes. Simula 4 índices con un ciclo en la terminal y une los resultados.
# Uso: scripts/prueba-local.sh [estrategia] [tareas]
source "$(dirname "$0")/comun.sh"
cargar_dataset

ESTRATEGIA="${1:-block}"
TAREAS="${2:-4}"
SALIDA="$DATOS_DIR/salida/local-$ESTRATEGIA"
rm -rf "$SALIDA"

for i in $(seq 0 $((TAREAS - 1))); do
  "$PY" "$RAIZ/app/worker.py" --index "$i" --total "$TAREAS" --strategy "$ESTRATEGIA" \
    --input "$DATOS_DIR/entrada/$CARPETA" --output "$SALIDA" --save-edges 1
done

"$PY" "$RAIZ/app/merge.py" "$SALIDA"
