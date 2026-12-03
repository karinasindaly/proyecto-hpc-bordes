#!/usr/bin/env bash
# Alternativa a GitHub Actions: construye y publica la imagen multi-plataforma desde tu laptop
# (Docker Desktop ya trae buildx y la emulación de arm64).
# Necesitas un token clásico de GitHub con permiso write:packages:
#   GitHub → Settings → Developer settings → Personal access tokens → Tokens (classic)
# Uso: GHCR_TOKEN=ghp_xxx examen/scripts/publicar-imagen.sh
set -euo pipefail
EXAMEN="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=../config.env
source "$EXAMEN/config.env"
USUARIO="$(echo "$IMAGEN" | cut -d/ -f2)"

: "${GHCR_TOKEN:?Define GHCR_TOKEN con tu token de GitHub (write:packages)}"
echo "$GHCR_TOKEN" | docker login ghcr.io -u "$USUARIO" --password-stdin

docker buildx create --name multi --use >/dev/null 2>&1 || docker buildx use multi
docker buildx build "$EXAMEN/../app" \
  --platform linux/amd64,linux/arm64 \
  --label "org.opencontainers.image.source=https://github.com/$USUARIO/proyecto-hpc-bordes" \
  -t "$IMAGEN" --push

docker buildx imagetools inspect "$IMAGEN" | tee "$EXAMEN/evidencias/04-imagen-ghcr.txt"
echo
echo "Recuerda hacer el paquete público: GitHub → Packages → bordes → Package settings → Change visibility."
