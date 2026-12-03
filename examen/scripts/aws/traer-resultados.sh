#!/usr/bin/env bash
# En tu laptop: copia del líder a tu repositorio local las carpetas examen/resultados y examen/evidencias
# (todo lo que generaron los experimentos), para hacer commit desde tu laptop.
source "$(dirname "$0")/comun-aws.sh"
requiere_aws
cargar_ips
permitir_mis_ips
IP="$(ip_publica "$LIDER")"
REMOTO="proyecto-hpc-bordes/examen"
for carpeta in resultados evidencias; do
  mkdir -p "$EXAMEN/$carpeta"
  scp "${OPC_SSH[@]}" -r "$USUARIO_VM@$IP:$REMOTO/$carpeta/." "$EXAMEN/$carpeta/"
done
echo "Copiado en $EXAMEN/resultados y $EXAMEN/evidencias"
echo "Siguiente: python examen/scripts/analyze_cluster.py  (si no lo corriste en el líder)"
