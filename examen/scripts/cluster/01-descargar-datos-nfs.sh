#!/usr/bin/env bash
# Parte 1 (en el líder): descarga el dataset del proyecto (DIV2K validación, 100 PNG 2K, ~430 MB)
# DIRECTAMENTE en el NFS: /srv/datos/entrada/DIV2K_valid_HR. Escribe /srv/datos/dataset.env.
# Es el mismo dataset que se usó en kind, para que la comparación sea justa.
source "$(dirname "$0")/comun.sh"

URL="https://data.vision.ee.ethz.ch/cvl/DIV2K/DIV2K_valid_HR.zip"
ARCHIVO="DIV2K_valid_HR.zip"
CARPETA="DIV2K_valid_HR"
mkdir -p "$DATOS_DIR/descargas" "$DATOS_DIR/entrada" "$DATOS_DIR/salida"
cd "$DATOS_DIR/descargas"

if [[ ! -f "$ARCHIVO" ]]; then
  echo "Descargando $URL ..."
  T0=$(date +%s)
  curl -fL --retry 3 -o "$ARCHIVO.part" "$URL"
  mv "$ARCHIVO.part" "$ARCHIVO"
  echo "Descarga: $(( $(date +%s) - T0 )) s"
fi
if [[ ! -d "$DATOS_DIR/entrada/$CARPETA" ]]; then
  echo "Descomprimiendo en $DATOS_DIR/entrada/ ..."
  "$PY" -m zipfile -e "$ARCHIVO" "$DATOS_DIR/entrada"
fi

NUM_FOTOS="$(find "$DATOS_DIR/entrada/$CARPETA" -type f -iname '*.png' | wc -l | tr -d ' ')"
cat > "$DATOS_DIR/dataset.env" <<EOF
DATASET=div2k
CARPETA=$CARPETA
NUM_FOTOS=$NUM_FOTOS
EOF

{
  echo "Dataset en el NFS del líder ($(hostname):$DATOS_DIR)"
  echo
  echo "\$ cat $DATOS_DIR/dataset.env"
  cat "$DATOS_DIR/dataset.env"
  echo
  echo "\$ du -sh $DATOS_DIR/entrada/$CARPETA"
  du -sh "$DATOS_DIR/entrada/$CARPETA"
  echo
  echo "\$ ls $DATOS_DIR/entrada/$CARPETA | head"
  ls -la "$DATOS_DIR/entrada/$CARPETA" | head -8
  echo "..."
  echo
  echo "\$ sudo exportfs -v"
  sudo exportfs -v
} | tee "$EVID/05-dataset-nfs.txt"
