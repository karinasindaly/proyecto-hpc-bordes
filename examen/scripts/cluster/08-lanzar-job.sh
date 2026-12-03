#!/usr/bin/env bash
# Defensa en vivo (en el líder): lanza un Job con el parallelism que pida el docente y muestra
# en qué nodo corre cada pod (se actualiza cada 2 s). Al final une los resultados.
# Uso: scripts/cluster/08-lanzar-job.sh <parallelism> [tareas=16] [estrategia=lpt]
source "$(dirname "$0")/comun.sh"
cargar_dataset
P="${1:?Uso: $0 <parallelism> [tareas] [estrategia]}"
TAREAS="${2:-16}"
EST="${3:-lpt}"
JOB="vivo-p$P"

kubectl get nodes -o wide
echo
aplicar_job "$JOB" "$P" "$TAREAS" "$EST" 1 -1 0
while [[ -z "$(estado_job "$JOB")" ]]; do
  clear 2>/dev/null || true   # sin terminal (nohup) clear falla: no debe detener el script
  echo "Job $JOB  (p=$P, tareas=$TAREAS, $EST)   T = $(t_job "$JOB") s"
  pods_job "$JOB"
  sleep 2
done
clear 2>/dev/null || true
pods_job "$JOB"
echo
echo "Terminó en T = $(t_job "$JOB") s  ($NUM_FOTOS fotos → $(awk -v n="$NUM_FOTOS" -v t="$(t_job "$JOB")" 'BEGIN{printf "%.2f", n/t}') fotos/s)"
echo "Pods por nodo:"
kubectl get pods -l job-run="$JOB" -o jsonpath='{range .items[*]}{.spec.nodeName}{"\n"}{end}' | sort | uniq -c
"$PY" "$APP/merge.py" "$DATOS_DIR/salida/$JOB" >/dev/null
echo "Mosaico: $DATOS_DIR/salida/$JOB/mosaico.png"
