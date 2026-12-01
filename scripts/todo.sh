#!/usr/bin/env bash
# Corre el proyecto completo de principio a fin. Se puede volver a correr:
# salta lo que ya está hecho y el barrido continúa donde se quedó.
source "$(dirname "$0")/comun.sh"
cd "$RAIZ"
mkdir -p "$RESULTADOS_DIR"
paso() { echo; echo "==================== $* ($(date '+%H:%M:%S')) ===================="; }

paso "0. Docker"
if ! docker info >/dev/null 2>&1; then
  if [[ "$ES_WINDOWS" == 1 && -x "/c/Program Files/Docker/Docker/Docker Desktop.exe" ]]; then
    echo "Abriendo Docker Desktop ..."
    "/c/Program Files/Docker/Docker/Docker Desktop.exe" >/dev/null 2>&1 &
  fi
  for _ in $(seq 1 90); do docker info >/dev/null 2>&1 && break; sleep 2; done
fi
docker info >/dev/null 2>&1 || { echo "Docker no responde. Abre Docker Desktop y vuelve a correr."; exit 1; }
echo "Docker listo. CPUs: $(docker info --format '{{.NCPU}}')  Memoria: $(docker info --format '{{.MemTotal}}' | awk '{printf "%.1f GB", $1/1073741824}')"

paso "1. Herramientas";          scripts/instalar-herramientas.sh
paso "2. Descarga de DIV2K";     scripts/descargar-datos.sh div2k
paso "3. Fase 1: prueba local";  [[ -f "$DATOS_DIR/salida/local-block/summary.json" ]] && echo "Ya hecha." || scripts/prueba-local.sh block 4
paso "4. Fase 2: clúster";       scripts/crear-cluster.sh
paso "5. Fase 2: primer Job";    [[ -f "$RESULTADOS_DIR/fase2_pods.txt" ]] && echo "Ya hecha." || scripts/fase2.sh
paso "6. Fase 3: prueba de fallo"; [[ -f "$RESULTADOS_DIR/prueba_fallo.txt" ]] && echo "Ya hecha." || scripts/prueba-fallo.sh
paso "7. Fase 3: barrido (36 ejecuciones)"; scripts/barrido.sh
paso "8. Fase 4: análisis";      "$PY" scripts/analyze.py
paso "TERMINADO"
