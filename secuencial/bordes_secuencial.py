#!/usr/bin/env python3
"""
Version SECUENCIAL base (referencia para todas las mediciones).

Un solo proceso recorre las 100 fotos de DIV2K en orden alfabetico y aplica el mismo
pipeline que los pods de Kubernetes (app/worker.py): escala de grises -> desenfoque
gaussiano -> Sobel -> umbral.

Por cada foto guarda la proporcion de pixeles de borde y una huella MD5 del mapa de bordes,
que sirven para verificar que las versiones paralelas den exactamente el mismo resultado.

Uso:
    python3 secuencial/bordes_secuencial.py --input datos/entrada --salida resultados/ep0203/ref_secuencial.csv
"""
import argparse
import csv
import hashlib
import os
import sys
import time

import numpy as np

# Reutiliza exactamente las mismas funciones del pipeline que usan los pods
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "app"))
from worker import listar_fotos, procesar  # noqa: E402


def procesar_foto(ruta_base, rel):
    """Procesa una foto y devuelve (foto, ancho, alto, proporcion_bordes, md5, ms)."""
    t = time.perf_counter()
    bordes, ancho, alto = procesar(os.path.join(ruta_base, rel))
    huella = hashlib.md5(np.packbits(bordes).tobytes()).hexdigest()
    ms = (time.perf_counter() - t) * 1000
    return rel, ancho, alto, round(float(bordes.mean()), 5), huella, round(ms, 2)


def guardar_csv(filas, destino):
    os.makedirs(os.path.dirname(destino) or ".", exist_ok=True)
    filas = sorted(filas, key=lambda f: f[0])  # mismo orden siempre
    with open(destino, "w", newline="") as f:
        w = csv.writer(f)
        w.writerow(["foto", "ancho", "alto", "proporcion_bordes", "md5_bordes", "milisegundos"])
        w.writerows(filas)


def ejecutar_secuencial(entrada, max_fotos=0):
    fotos = listar_fotos(entrada, max_fotos)
    t0 = time.perf_counter()
    filas = [procesar_foto(entrada, rel) for rel, _ in fotos]
    return filas, time.perf_counter() - t0


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--input", default="datos/entrada")
    ap.add_argument("--salida", default="resultados/ep0203/ref_secuencial.csv")
    ap.add_argument("--max-fotos", type=int, default=0)
    a = ap.parse_args()
    filas, t = ejecutar_secuencial(a.input, a.max_fotos)
    guardar_csv(filas, a.salida)
    print(f"Secuencial: {len(filas)} fotos en {t:.2f} s -> {a.salida}")
