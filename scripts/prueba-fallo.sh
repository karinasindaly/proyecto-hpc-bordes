#!/usr/bin/env bash
# Fase 3: tolerancia a fallos. El índice 3 sale con código 1 en su primer intento;
# backoffLimitPerIndex hace que Kubernetes reintente SOLO ese índice.
source "$(dirname "$0")/comun.sh"
cargar_dataset
mkdir -p "$RESULTADOS_DIR"

JOB="prueba-fallo"
rm -rf "$DATOS_DIR/salida/$JOB"
lanzar_job "$JOB" 4 16 lpt 0 3 0

OUT="$RESULTADOS_DIR/prueba_fallo.txt"
{
  echo "===== kubectl get pods (observa 2 pods para el índice 3) ====="
  kubectl get pods -l job-run="$JOB" -o wide -L batch.kubernetes.io/job-completion-index
  echo
  echo "===== kubectl describe job $JOB ====="
  kubectl describe job "$JOB"
  echo
  echo "===== Logs de los pods del índice 3 ====="
  for pod in $(kubectl get pods -l job-run="$JOB",batch.kubernetes.io/job-completion-index=3 -o name); do
    echo "--- $pod"
    kubectl logs "$pod" || true
  done
} | tee "$OUT"

echo
echo "Evidencia guardada en $OUT"
