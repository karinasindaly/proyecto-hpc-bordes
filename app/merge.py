#!/usr/bin/env python3
"""
merge.py — Une los resultados parciales de todos los índices.

Entrada : carpeta de una corrida con part-XXXX.csv / part-XXXX.json (y opcionalmente bordes/)
Salida  : resultados.csv  (todas las fotos)
          summary.json    (tiempos por índice, desbalance I, pods por nodo)
          mosaico.png     (si existen imágenes de bordes)

Desbalance:  I = max_i(t_i) / mean(t_i), con t_i = compute_seconds de cada pod.
Un valor cercano a 1 indica reparto parejo.

Uso: python merge.py <carpeta_corrida> [--json-only]
     --json-only imprime el summary en una línea (lo usa el script de barrido).
"""
import argparse
import csv
import glob
import json
import math
import os
import sys
from collections import Counter

import numpy as np
from PIL import Image

LADO = 256          # tamaño de cada celda del mosaico
MAX_MOSAICO = 36    # número máximo de imágenes en el mosaico


def unir_csv(carpeta):
    partes = sorted(glob.glob(os.path.join(carpeta, "part-*.csv")))
    encabezado, filas = None, []
    for p in partes:
        with open(p, newline="") as f:
            r = csv.reader(f)
            enc = next(r)
            encabezado = encabezado or enc
            filas.extend(r)
    if encabezado:
        with open(os.path.join(carpeta, "resultados.csv"), "w", newline="") as f:
            w = csv.writer(f)
            w.writerow(encabezado)
            w.writerows(filas)
    return encabezado, filas


def resumen(carpeta):
    partes = []
    for p in sorted(glob.glob(os.path.join(carpeta, "part-*.json"))):
        with open(p) as f:
            partes.append(json.load(f))
    if not partes:
        sys.exit(f"No hay part-*.json en {carpeta}")

    t = np.array([p["compute_seconds"] for p in partes], dtype=float)
    media = float(t.mean())
    desbalance = float(t.max() / media) if media > 0 else float("nan")
    lento = max(partes, key=lambda p: p["compute_seconds"])

    return {
        "carpeta": os.path.abspath(carpeta),
        "estrategia": partes[0].get("estrategia"),
        "tareas_esperadas": partes[0].get("total_tareas"),
        "tareas_encontradas": len(partes),
        "fotos_procesadas": int(sum(p["fotos_asignadas"] for p in partes)),
        "errores": int(sum(p["errores"] for p in partes)),
        "compute_max_s": round(float(t.max()), 4),
        "compute_min_s": round(float(t.min()), 4),
        "compute_promedio_s": round(media, 4),
        "desbalance_I": round(desbalance, 4),
        "indice_mas_lento": lento["indice"],
        "list_seconds_promedio": round(float(np.mean([p["list_seconds"] for p in partes])), 4),
        "pods_por_nodo": dict(Counter(p["nodo"] for p in partes)),
        "por_indice": [
            {k: p[k] for k in ("indice", "nodo", "fotos_asignadas", "bytes_asignados",
                               "list_seconds", "compute_seconds", "total_seconds", "inicio", "fin")}
            for p in sorted(partes, key=lambda x: x["indice"])
        ],
    }


def mosaico(carpeta):
    imgs = sorted(glob.glob(os.path.join(carpeta, "bordes", "*.png")))[:MAX_MOSAICO]
    if not imgs:
        return None
    cols = math.ceil(math.sqrt(len(imgs)))
    filas = math.ceil(len(imgs) / cols)
    lienzo = Image.new("L", (cols * LADO, filas * LADO), 0)
    for i, ruta in enumerate(imgs):
        with Image.open(ruta) as im:
            im = im.convert("L")
            im.thumbnail((LADO, LADO))
            x = (i % cols) * LADO + (LADO - im.width) // 2
            y = (i // cols) * LADO + (LADO - im.height) // 2
            lienzo.paste(im, (x, y))
    destino = os.path.join(carpeta, "mosaico.png")
    lienzo.save(destino)
    return destino


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("carpeta")
    ap.add_argument("--json-only", action="store_true")
    a = ap.parse_args()

    unir_csv(a.carpeta)
    s = resumen(a.carpeta)
    m = mosaico(a.carpeta)
    s["mosaico"] = m
    with open(os.path.join(a.carpeta, "summary.json"), "w") as f:
        json.dump(s, f, indent=2, ensure_ascii=False)

    if a.json_only:
        print(json.dumps(s, ensure_ascii=False))
        return
    print(f"Tareas: {s['tareas_encontradas']}/{s['tareas_esperadas']}  "
          f"Fotos: {s['fotos_procesadas']}  Errores: {s['errores']}")
    print(f"Desbalance I = {s['desbalance_I']}  (índice más lento: {s['indice_mas_lento']})")
    print(f"Pods por nodo: {s['pods_por_nodo']}")
    if m:
        print(f"Mosaico: {m}")


if __name__ == "__main__":
    main()
