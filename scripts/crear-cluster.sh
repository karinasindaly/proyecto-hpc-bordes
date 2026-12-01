#!/usr/bin/env bash
# Crea el clúster kind (1 control-plane + 3 workers con datos/ montada en /data),
# construye la imagen bordes:1.0 y la carga en los nodos.
source "$(dirname "$0")/comun.sh"

mkdir -p "$DATOS_DIR/entrada" "$DATOS_DIR/salida"
export DATOS_DIR="$DATOS_DIR_HOST"

if kind get clusters 2>/dev/null | grep -qx "$CLUSTER"; then
  echo "El clúster $CLUSTER ya existe."
else
  render "$RAIZ/k8s/kind-config.yaml" > "$RAIZ/k8s/.kind-config.generado.yaml"
  kind create cluster --config "$RAIZ/k8s/.kind-config.generado.yaml"
fi

echo "Construyendo la imagen $IMAGEN ..."
docker build -t "$IMAGEN" "$RAIZ/app"

echo "Cargando la imagen en los nodos de kind ..."
kind load docker-image "$IMAGEN" --name "$CLUSTER"

kubectl get nodes -o wide
