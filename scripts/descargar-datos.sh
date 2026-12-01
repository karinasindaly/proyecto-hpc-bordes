#!/usr/bin/env bash
# Descarga y descomprime el dataset en datos/entrada/ y escribe datos/dataset.env
# Uso: scripts/descargar-datos.sh div2k
#      (imagenette también está soportado, para la extensión de comparar con otro dataset)
source "$(dirname "$0")/comun.sh"

DS="${1:-div2k}"
mkdir -p "$DATOS_DIR/entrada" "$DATOS_DIR/salida" "$DATOS_DIR/descargas"
cd "$DATOS_DIR/descargas"

case "$DS" in
  div2k)
    URL="https://data.vision.ee.ethz.ch/cvl/DIV2K/DIV2K_valid_HR.zip"   # ~430 MB, 100 PNG 2K
    ARCHIVO="DIV2K_valid_HR.zip"
    CARPETA="DIV2K_valid_HR"
    ;;
  imagenette)
    URL="https://s3.amazonaws.com/fast-ai-imageclas/imagenette2.tgz"     # ~1.45 GiB
    ARCHIVO="imagenette2.tgz"
    CARPETA="imagenette2/val"
    ;;
  *)
    echo "Dataset no soportado: $DS (usa div2k o imagenette)" >&2
    exit 1
    ;;
esac

if [[ ! -f "$ARCHIVO" ]]; then
  echo "Descargando $URL ..."
  curl -fL --retry 3 -o "$ARCHIVO.part" "$URL"
  mv "$ARCHIVO.part" "$ARCHIVO"
else
  echo "Ya existe $ARCHIVO, no se vuelve a descargar."
fi

if [[ ! -d "$DATOS_DIR/entrada/$CARPETA" ]]; then
  echo "Descomprimiendo en datos/entrada/ ..."
  case "$ARCHIVO" in
    *.zip) "$PY" -m zipfile -e "$ARCHIVO" "$DATOS_DIR/entrada" ;;
    *.tgz) tar -xzf "$ARCHIVO" -C "$DATOS_DIR/entrada" ;;
  esac
fi

NUM_FOTOS="$(find "$DATOS_DIR/entrada/$CARPETA" -type f \
  \( -iname '*.png' -o -iname '*.jpg' -o -iname '*.jpeg' \) | wc -l | tr -d ' ')"

cat > "$DATOS_DIR/dataset.env" <<EOF
DATASET=$DS
CARPETA=$CARPETA
NUM_FOTOS=$NUM_FOTOS
EOF

echo "Listo: $NUM_FOTOS fotos en datos/entrada/$CARPETA"
echo "Tamaños (los 5 más grandes y los 5 más chicos):"
find "$DATOS_DIR/entrada/$CARPETA" -type f -printf '%s\t%f\n' | sort -n | \
  awk -F'\t' '{a[NR]=$0} END {for(i=NR;i>NR-5&&i>0;i--) print "  " a[i]; print "  ..."; for(i=5;i>0;i--) if(i<=NR) print "  " a[i]}'
