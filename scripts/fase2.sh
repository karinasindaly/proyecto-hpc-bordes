#!/usr/bin/env bash
# Fase 2: primer Job indexado con 8 tareas y 4 en paralelo, guardando las imágenes de bordes.
# (El enunciado dice 400 fotos; DIV2K solo tiene 100, así que se usan todas.)
source "$(dirname "$0")/comun.sh"
cargar_dataset
mkdir -p "$RESULTADOS_DIR"

JOB="fase2-p4"
lanzar_job "$JOB" 4 8 block 1 -1 400

echo
echo "En qué nodo corrió cada índice:"
kubectl get pods -l job-run="$JOB" -o wide \
  -L batch.kubernetes.io/job-completion-index | tee "$RESULTADOS_DIR/fase2_pods.txt"

"$PY" "$RAIZ/app/merge.py" "$DATOS_DIR/salida/$JOB"
cp "$DATOS_DIR/salida/$JOB/mosaico.png" "$RESULTADOS_DIR/mosaico_fase2.png" 2>/dev/null || true
echo "Evidencia guardada en resultados/fase2_pods.txt y resultados/mosaico_fase2.png"
