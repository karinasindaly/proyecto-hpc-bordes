#!/usr/bin/env bash
# Descarga kind y kubectl en bin/ (si no están ya en el PATH) y verifica las librerías de Python.
# Funciona en Linux/WSL y en Windows con Git Bash.
source "$(dirname "$0")/comun.sh"
mkdir -p "$RAIZ/bin"

KIND_V="v0.29.0"
KUBECTL_V="v1.33.1"
if [[ "$ES_WINDOWS" == 1 ]]; then
  KIND_URL="https://kind.sigs.k8s.io/dl/$KIND_V/kind-windows-amd64";         KIND_BIN="$RAIZ/bin/kind.exe"
  KUBECTL_URL="https://dl.k8s.io/release/$KUBECTL_V/bin/windows/amd64/kubectl.exe"; KUBECTL_BIN="$RAIZ/bin/kubectl.exe"
else
  KIND_URL="https://kind.sigs.k8s.io/dl/$KIND_V/kind-linux-amd64";           KIND_BIN="$RAIZ/bin/kind"
  KUBECTL_URL="https://dl.k8s.io/release/$KUBECTL_V/bin/linux/amd64/kubectl"; KUBECTL_BIN="$RAIZ/bin/kubectl"
fi

if ! kind version >/dev/null 2>&1; then
  echo "Descargando kind $KIND_V ..."
  curl -fsSL -o "$KIND_BIN" "$KIND_URL" && chmod +x "$KIND_BIN"
fi
if ! kubectl version --client >/dev/null 2>&1; then
  echo "Descargando kubectl $KUBECTL_V ..."
  curl -fsSL -o "$KUBECTL_BIN" "$KUBECTL_URL" && chmod +x "$KUBECTL_BIN"
fi

if ! "$PY" -c "import numpy, PIL, matplotlib" >/dev/null 2>&1; then
  echo "Instalando numpy, pillow y matplotlib ..."
  "$PY" -m pip install --quiet numpy pillow matplotlib
fi

echo "kind:    $(kind version)"
echo "kubectl: $(kubectl version --client 2>/dev/null | head -1)"
echo "python:  $("$PY" --version) ($PY)"
echo "docker:  $(docker version --format '{{.Server.Version}}' 2>/dev/null || echo 'NO RESPONDE: abre Docker Desktop')"
