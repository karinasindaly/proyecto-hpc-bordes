#!/usr/bin/env bash
# Defensa en vivo (en el líder): prueba de fallo a mitad de un Job.
# Uso:
#   scripts/cluster/07-prueba-fallo.sh hpc-worker1          -> drena el nodo (kubectl drain)
#   scripts/cluster/07-prueba-fallo.sh hpc-worker1 apagar   -> apaga la VM (sudo poweroff)
#   PARALELISMO=3 TAREAS=3 scripts/cluster/07-prueba-fallo.sh hpc-worker2
# Por defecto: 3 tareas (≈33 fotos por pod) guardando las imágenes de bordes, para que cada pod tarde
# lo suficiente y el drenado lo alcance a la mitad (en AWS cada foto tarda ~0.2 s).
#
# Qué pasa con los índices que corrían en ese nodo:
#  - drain: el nodo queda cordoned (no recibe pods nuevos) y sus pods se DESALOJAN. El controlador del
#    Job ve que esos índices no terminaron y crea un pod nuevo para cada uno, con el MISMO índice, en
#    otro nodo. Los índices que ya habían terminado no se repiten (sus part-XXXX.* ya están en el NFS).
#    Cada desalojo cuenta como 1 fallo del índice; backoffLimitPerIndex: 2 permite 2 reintentos.
#  - apagar: el nodo deja de reportarse y a los ~40 s pasa a NotReady. Por las tolerations de 30 s del
#    Job, sus pods se marcan para borrar, pero el kubelet ya no puede confirmarlo y quedan en
#    Terminating. Se pone el taint node.kubernetes.io/out-of-service (apagado no ordenado) para que
#    Kubernetes los dé por muertos; el Job recrea esos índices en los nodos vivos y termina.
#  - Como los datos están en el NFS del líder, el nodo nuevo lee las mismas fotos y escribe en la misma
#    carpeta: no hay que copiar nada.
# Evidencia: examen/evidencias/09-prueba-fallo-<modo>.txt
source "$(dirname "$0")/comun.sh"
cargar_dataset
NODO="${1:?Uso: $0 <nodo> [drain|apagar]}"
MODO="${2:-drain}"
P="${PARALELISMO:-$(nucleos_totales)}"
TAREAS="${TAREAS:-3}"
JOB="fallo-$MODO"
OUT="$EVID/09-prueba-fallo-$MODO.txt"
kubectl get node "$NODO" >/dev/null
[[ "$NODO" == "$(hostname)" ]] && { echo "No drenes/apagues el líder: ahí están el control-plane y el NFS." >&2; exit 1; }

registro() { echo "[$(date +%T)] $*" | tee -a "$OUT"; }
: > "$OUT"
registro "Job $JOB: $TAREAS tareas, parallelism $P, estrategia lpt. Nodo a fallar: $NODO ($MODO)"
aplicar_job "$JOB" "$P" "$TAREAS" lpt 1 -1 0

registro "Esperando a que haya pods corriendo en $NODO..."
until kubectl get pods -l job-run="$JOB" --field-selector "spec.nodeName=$NODO,status.phase=Running" \
        --no-headers 2>/dev/null | grep -q .; do sleep 1; done
sleep 2   # que ya lleven un par de segundos procesando
# Pods que estaban corriendo en el nodo justo antes del fallo: índice -> pod
ANTES="$(kubectl get pods -l job-run="$JOB" --field-selector "spec.nodeName=$NODO,status.phase=Running" \
  -o jsonpath='{range .items[*]}{.metadata.labels.batch\.kubernetes\.io/job-completion-index}{" "}{.metadata.name}{"\n"}{end}')"
{
  echo; echo "----- ANTES del fallo -----"
  pods_job "$JOB"
  echo
  echo "Índices corriendo en $NODO:"
  kubectl get pods -l job-run="$JOB" --field-selector "spec.nodeName=$NODO,status.phase=Running" \
    -o jsonpath='{range .items[*]}{.metadata.labels.batch\.kubernetes\.io/job-completion-index}{" "}{end}'
  echo
} | tee -a "$OUT"

if [[ "$MODO" == "apagar" ]]; then
  registro "Apagando $NODO (sudo poweroff)..."
  en_nodo "$NODO" "sudo systemctl poweroff" || true
  registro "Esperando a que $NODO esté NotReady..."
  until kubectl get node "$NODO" --no-headers | grep -q NotReady; do sleep 2; done
  kubectl get nodes | tee -a "$OUT"
  registro "Taint out-of-service: el nodo está apagado, sus pods se dan por terminados"
  kubectl taint nodes "$NODO" node.kubernetes.io/out-of-service=nodeshutdown:NoExecute --overwrite | tee -a "$OUT"
else
  registro "\$ kubectl drain $NODO --ignore-daemonsets --delete-emptydir-data"
  kubectl drain "$NODO" --ignore-daemonsets --delete-emptydir-data 2>&1 | tee -a "$OUT"
fi

{
  echo; echo "----- DESPUÉS del fallo (el Job sigue) -----"
  kubectl get nodes
  echo
  pods_job "$JOB"
} | tee -a "$OUT"

E="$(esperar_job "$JOB")"
registro "Job $JOB terminó: $E en $(t_job "$JOB") s"
"$PY" "$APP/merge.py" "$DATOS_DIR/salida/$JOB" --json-only > "$RES/fallo-$MODO-summary.json"
{
  echo; echo "----- FINAL -----"
  kubectl get job "$JOB"
  echo
  pods_job "$JOB"
  echo
  echo "Índices que corrían en $NODO al fallar y dónde se volvieron a ejecutar:"
  if [[ -z "$ANTES" ]]; then
    echo "  (ninguno: los pods de $NODO ya habían terminado; repite con menos TAREAS)"
  fi
  while read -r idx pod_viejo; do
    [[ -z "$idx" ]] && continue
    nuevo="$(kubectl get pods -l "job-run=$JOB,batch.kubernetes.io/job-completion-index=$idx" \
      -o jsonpath='{range .items[*]}{.metadata.name}{" en "}{.spec.nodeName}{" ("}{.status.phase}{")"}{end}')"
    echo "  índice $idx: $pod_viejo (en $NODO, interrumpido) -> $nuevo"
  done <<< "$ANTES"
  echo
  echo "Resultado unido por merge.py:"
  "$PY" -c 'import json,sys; s=json.load(open(sys.argv[1])); [print(f"  {k}: {s[k]}") for k in ("tareas_esperadas","tareas_encontradas","fotos_procesadas","errores","pods_por_nodo")]' "$RES/fallo-$MODO-summary.json"
  echo
  echo "\$ kubectl describe job $JOB  (eventos)"
  kubectl describe job "$JOB" | sed -n '/Events:/,$p'
} | tee -a "$OUT"

echo
if [[ "$MODO" == "apagar" ]]; then
  if [[ "$NUBE" == "aws" ]]; then
    echo "Para regresar el nodo: en la consola de AWS (EC2 → Instancias → $NODO → Iniciar) o en tu laptop:"
    echo "  aws ec2 start-instances --instance-ids <id de $NODO>"
  else
    echo "Para regresar el nodo: en tu laptop  az vm start -g $GRUPO -n $NODO"
  fi
  echo "y luego aquí: kubectl taint nodes $NODO node.kubernetes.io/out-of-service- && kubectl uncordon $NODO"
else
  echo "Para regresar el nodo: kubectl uncordon $NODO"
fi
echo "Evidencia: $OUT"
