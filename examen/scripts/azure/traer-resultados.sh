#!/usr/bin/env bash
# En tu laptop: copia del líder a tu repositorio local las carpetas examen/resultados y examen/evidencias
# (todo lo que generaron los experimentos), para hacer commit desde tu laptop.
source "$(dirname "$0")/comun-azure.sh"
requiere_az
IP="$(ip_publica "$LIDER")"
REMOTO="proyecto-hpc-bordes/examen"
for carpeta in resultados evidencias; do
  mkdir -p "$EXAMEN/$carpeta"
  scp "${OPC_SSH[@]}" -r "$USUARIO_VM@$IP:$REMOTO/$carpeta/." "$EXAMEN/$carpeta/"
done
echo "Copiado en $EXAMEN/resultados y $EXAMEN/evidencias"
echo "Siguiente: python3 examen/scripts/analyze_cluster.py  (si no lo corriste en el líder)"
