#!/usr/bin/env bash
# Borra el clúster kind (las fotos y resultados en datos/ y resultados/ se conservan).
source "$(dirname "$0")/comun.sh"
kind delete cluster --name "$CLUSTER"
