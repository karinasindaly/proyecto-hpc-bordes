#!/usr/bin/env bash
# Parte 2 (en el líder): corrida de demostración = 8 tareas, 4 en paralelo, guardando salidas.
# El enunciado dice 400 fotos; DIV2K (el dataset del proyecto) tiene 100, así que se usan las 100.
# Evidencia: pods en al menos 3 nodos distintos + mosaico generado.
# Es la PRIMERA corrida: cada nodo descarga la imagen de GHCR aquí (arranque en frío).
source "$(dirname "$0")/comun.sh"
cargar_dataset
JOB="demo-cluster"

aplicar_job "$JOB" 4 8 lpt 1 -1 0
echo "Pods en vivo (se actualiza cada 3 s):"
while [[ -z "$(estado_job "$JOB")" ]]; do
  clear 2>/dev/null || true   # sin terminal (nohup) clear falla: no debe detener el script
  pods_job "$JOB"
  sleep 3
done

"$PY" "$APP/merge.py" "$DATOS_DIR/salida/$JOB" >/dev/null
cp "$DATOS_DIR/salida/$JOB/mosaico.png" "$RES/mosaico_cluster.png"
cp "$DATOS_DIR/salida/$JOB/resultados.csv" "$RES/demo_resultados.csv"
cp "$DATOS_DIR/salida/$JOB/summary.json" "$RES/demo_summary.json"

{
  echo "Corrida de demostración: 8 tareas, parallelism 4, estrategia lpt, $NUM_FOTOS fotos, T = $(t_job "$JOB") s"
  echo
  echo "\$ kubectl get pods -l job-run=$JOB -o wide"
  pods_job "$JOB"
  echo
  echo "Pods por nodo:"
  kubectl get pods -l job-run="$JOB" -o jsonpath='{range .items[*]}{.spec.nodeName}{"\n"}{end}' | sort | uniq -c
  echo
  echo "\$ kubectl get job $JOB"
  kubectl get job "$JOB"
  echo
  echo "Eventos de descarga de la imagen (primera vez en cada nodo):"
  kubectl get events --field-selector reason=Pulled -o custom-columns=POD:.involvedObject.name,MENSAJE:.message --no-headers \
    | grep "$JOB" || true
  echo
  echo "Resumen de merge.py (fotos procesadas, errores, desbalance):"
  "$PY" -c 'import json,sys; s=json.load(open(sys.argv[1])); [print(f"  {k}: {s[k]}") for k in ("fotos_procesadas","errores","desbalance_I","pods_por_nodo")]' "$RES/demo_summary.json"
} | tee "$EVID/07-demo-pods-nodos.txt"

N_NODOS="$(kubectl get pods -l job-run="$JOB" -o jsonpath='{range .items[*]}{.spec.nodeName}{"\n"}{end}' | sort -u | wc -l)"
echo
echo "Mosaico: examen/resultados/mosaico_cluster.png — los pods corrieron en $N_NODOS nodos distintos."
(( N_NODOS >= 3 )) || echo "!! Menos de 3 nodos. Vuelve a correrlo; si persiste, revisa kubectl describe nodes."
