#!/usr/bin/env bash
# Demostración en vivo (5 min): lanza un Job, muestra los pods repartidos en nodos y arma el mosaico.
source "$(dirname "$0")/comun.sh"
cargar_dataset
mkdir -p "$RESULTADOS_DIR"

JOB="demo"
rm -rf "$DATOS_DIR/salida/$JOB"

export JOB_NAME="$JOB" PARALLELISM=8 COMPLETIONS=16 STRATEGY=lpt SAVE_EDGES=1 FAIL_INDEX=-1 MAX_PHOTOS=0
export CPU_REQUEST="${CPU_REQUEST:-500m}" CPU_LIMIT="${CPU_LIMIT:-1}"
mkdir -p "$DATOS_DIR/salida/$JOB"
kubectl delete job "$JOB" --ignore-not-found --wait=true >/dev/null
envsubst < "$RAIZ/k8s/job-template.yaml" | kubectl apply -f -

echo "Pods en vivo (se actualiza cada 3 s hasta que el Job termina):"
while true; do
  clear
  kubectl get pods -l job-run="$JOB" -o wide -L batch.kubernetes.io/job-completion-index
  estado="$(kubectl get job "$JOB" -o jsonpath='{range .status.conditions[?(@.status=="True")]}{.type}{" "}{end}')"
  [[ "$estado" == *Complete* || "$estado" == *Failed* ]] && break
  sleep 3
done

echo
kubectl get pods -l job-run="$JOB" -o wide -L batch.kubernetes.io/job-completion-index
"$PY" "$RAIZ/app/merge.py" "$DATOS_DIR/salida/$JOB"
cp "$DATOS_DIR/salida/$JOB/mosaico.png" "$RESULTADOS_DIR/mosaico_demo.png"
echo "Mosaico: resultados/mosaico_demo.png"
