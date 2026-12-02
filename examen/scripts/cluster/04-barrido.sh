#!/usr/bin/env bash
# Parte 3 (en el líder): barrido de experimentos en el clúster real.
#   estrategias block y lpt  x  parallelism 1, 2, 4, 8 (+ el total de núcleos si no está en la lista)
#   x 3 repeticiones, siempre 16 tareas, sin guardar imágenes (igual que el barrido de kind).
# Resultado: examen/resultados/tiempos-cluster.csv (mismas columnas que resultados/tiempos.csv de kind
# + núcleos del clúster). Si se interrumpe, al volver a correrlo se salta lo que ya está.
# Opcional: PARALELISMOS="1 2 4 8 12" REPETICIONES=3 scripts/cluster/04-barrido.sh
source "$(dirname "$0")/comun.sh"
cargar_dataset

CSV="$RES/tiempos-cluster.csv"
ESTRATEGIAS=(block lpt)
NUCLEOS="$(nucleos_totales)"
read -r -a PARALELISMOS <<< "${PARALELISMOS:-1 2 4 8}"
if [[ ! " ${PARALELISMOS[*]} " == *" $NUCLEOS "* ]] && (( NUCLEOS <= 16 )); then
  PARALELISMOS+=("$NUCLEOS")               # "hasta el total de núcleos disponibles"
fi
REPETICIONES="${REPETICIONES:-3}"
TAREAS=16
echo "Clúster con $NUCLEOS núcleos. Paralelismos: ${PARALELISMOS[*]}"

if [[ ! -f "$CSV" ]]; then
  echo "dataset,estrategia,parallelism,repeticion,job,T_segundos,desbalance_I,compute_max_s,compute_promedio_s,list_seconds_promedio,indice_mas_lento,pods_por_nodo,nucleos_cluster" > "$CSV"
fi

echo "== Precalentando la imagen en todos los nodos (el barrido no debe medir descargas) =="
precalentar_imagen

total=$(( ${#ESTRATEGIAS[@]} * ${#PARALELISMOS[@]} * REPETICIONES ))
n=0
mkdir -p "$RES/summaries"
for rep in $(seq 1 "$REPETICIONES"); do      # repeticiones por fuera: reduce el sesgo por calentamiento
  for est in "${ESTRATEGIAS[@]}"; do
    for p in "${PARALELISMOS[@]}"; do
      n=$((n + 1))
      JOB="cl-${est}-p${p}-r${rep}"
      if grep -q ",${JOB}," "$CSV"; then
        echo "[$n/$total] $JOB ya está en tiempos-cluster.csv, se salta."
        continue
      fi
      echo "[$n/$total] estrategia=$est p=$p repetición=$rep"
      lanzar_job "$JOB" "$p" "$TAREAS" "$est" 0 -1 0

      S="$("$PY" "$APP/merge.py" "$DATOS_DIR/salida/$JOB" --json-only)"
      FILA="$(echo "$S" | "$PY" -c '
import json, sys
s = json.load(sys.stdin)
nodos = ";".join(f"{k}={v}" for k, v in sorted(s["pods_por_nodo"].items()))
print(",".join(str(x) for x in [s["desbalance_I"], s["compute_max_s"], s["compute_promedio_s"],
                                 s["list_seconds_promedio"], s["indice_mas_lento"], nodos]))')"
      echo "${DATASET},${est},${p},${rep},${JOB},${T_SEGUNDOS},${FILA},${NUCLEOS}" >> "$CSV"

      cp "$DATOS_DIR/salida/$JOB/summary.json" "$RES/summaries/$JOB.json"
      cp "$DATOS_DIR/salida/$JOB/resultados.csv" "$RES/summaries/$JOB.resultados.csv"
      kubectl get job "$JOB" -o json > "$RES/summaries/$JOB.job.json"
      kubectl delete job "$JOB" --wait=true >/dev/null
      rm -rf "${DATOS_DIR:?}/salida/$JOB"
    done
  done
done

echo
echo "Barrido terminado: $(($(wc -l < "$CSV") - 1)) filas en $CSV"
echo "Siguiente: scripts/cluster/05-arranque-imagen.sh"
