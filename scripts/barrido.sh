#!/usr/bin/env bash
# Fase 3: barrido completo = 3 estrategias x 4 niveles de paralelismo x 3 repeticiones = 36 ejecuciones.
# Siempre 16 tareas. No guarda imágenes de bordes, solo tiempos.
# Resultado: resultados/tiempos.csv (se va escribiendo fila por fila; si se interrumpe,
# al volver a correrlo se salta las combinaciones que ya están).
source "$(dirname "$0")/comun.sh"
cargar_dataset
mkdir -p "$RESULTADOS_DIR"

CSV="$RESULTADOS_DIR/tiempos.csv"
ESTRATEGIAS=(block cyclic lpt)
PARALELISMOS=(1 2 4 8)
REPETICIONES=3
TAREAS=16

if [[ ! -f "$CSV" ]]; then
  echo "dataset,estrategia,parallelism,repeticion,job,T_segundos,desbalance_I,compute_max_s,compute_promedio_s,list_seconds_promedio,indice_mas_lento,pods_por_nodo" > "$CSV"
fi

total=$(( ${#ESTRATEGIAS[@]} * ${#PARALELISMOS[@]} * REPETICIONES ))
n=0
for rep in $(seq 1 $REPETICIONES); do          # repeticiones por fuera: reduce sesgo por calentamiento
  for est in "${ESTRATEGIAS[@]}"; do
    for p in "${PARALELISMOS[@]}"; do
      n=$((n + 1))
      JOB="bd-${est}-p${p}-r${rep}"
      if grep -q ",${JOB}," "$CSV"; then
        echo "[$n/$total] $JOB ya está en tiempos.csv, se salta."
        continue
      fi
      echo "[$n/$total] estrategia=$est p=$p repetición=$rep"
      rm -rf "$DATOS_DIR/salida/$JOB"
      lanzar_job "$JOB" "$p" "$TAREAS" "$est" 0 -1 0

      S="$("$PY" "$RAIZ/app/merge.py" "$DATOS_DIR/salida/$JOB" --json-only)"
      FILA="$(echo "$S" | "$PY" -c '
import json, sys
s = json.load(sys.stdin)
nodos = ";".join(f"{k}={v}" for k, v in sorted(s["pods_por_nodo"].items()))
print(",".join(str(x) for x in [s["desbalance_I"], s["compute_max_s"], s["compute_promedio_s"],
                                 s["list_seconds_promedio"], s["indice_mas_lento"], nodos]))')"
      echo "${DATASET},${est},${p},${rep},${JOB},${T_SEGUNDOS},${FILA}" >> "$CSV"

      # Se conserva el summary de cada corrida para el análisis del desbalance
      mkdir -p "$RESULTADOS_DIR/summaries"
      cp "$DATOS_DIR/salida/$JOB/summary.json" "$RESULTADOS_DIR/summaries/$JOB.json"
      cp "$DATOS_DIR/salida/$JOB/resultados.csv" "$RESULTADOS_DIR/summaries/$JOB.resultados.csv"
      kubectl get job "$JOB" -o json > "$RESULTADOS_DIR/summaries/$JOB.job.json"   # startTime real del Job
      kubectl delete job "$JOB" --wait=true >/dev/null
    done
  done
done

echo
echo "Barrido terminado: $(($(wc -l < "$CSV") - 1)) filas en $CSV"
echo "Siguiente paso: python3 scripts/analyze.py"
