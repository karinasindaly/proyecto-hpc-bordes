#!/usr/bin/env python3
"""
worker.py — Detección de bordes por lotes (un pod = un índice del Job indexado).

Cada pod:
  1. Lista las fotos de la carpeta de entrada SIEMPRE en el mismo orden (alfabético).
  2. Decide qué fotos le tocan según su índice, el total de tareas y la estrategia:
       block  -> bloques contiguos de la lista ordenada
       cyclic -> la foto i va a la tarea i mod N
       lpt    -> fotos ordenadas de mayor a menor tamaño de archivo; cada una
                 se asigna a la tarea con menos carga acumulada (Longest Processing Time)
  3. Aplica: escala de grises -> desenfoque gaussiano -> Sobel -> umbral.
  4. Escribe part-XXXX.csv (una fila por foto) y part-XXXX.json (tiempos y nodo).

Configuración por variables de entorno (las pone el manifiesto del Job) o por argumentos:
  JOB_COMPLETION_INDEX  índice de este pod (lo pone Kubernetes)
  TOTAL_TASKS           número total de tareas (completions)
  STRATEGY              block | cyclic | lpt
  INPUT_DIR             carpeta con las fotos            (def. /data/entrada)
  OUTPUT_DIR            carpeta de salida de esta corrida (def. /data/salida/local)
  MAX_PHOTOS            usar solo las primeras N fotos (0 = todas)
  SAVE_EDGES            1 = guardar miniaturas de bordes para el mosaico
  FAIL_INDEX            índice que falla a propósito en su primer intento (-1 = ninguno)
  NODE_NAME / POD_NAME  los inyecta Kubernetes (Downward API)
"""
import argparse
import csv
import heapq
import json
import os
import socket
import sys
import time
from datetime import datetime, timezone

import numpy as np
from PIL import Image

EXTENSIONES = (".png", ".jpg", ".jpeg", ".bmp", ".tif", ".tiff")
MINIATURA = 256  # lado máximo de las imágenes de bordes guardadas para el mosaico


# --------------------------------------------------------------------------- reparto
def listar_fotos(carpeta, max_fotos=0):
    """Lista recursiva y ordenada: todos los pods obtienen exactamente la misma lista."""
    fotos = []
    for raiz, _, archivos in os.walk(carpeta):
        for nombre in archivos:
            if nombre.lower().endswith(EXTENSIONES):
                ruta = os.path.join(raiz, nombre)
                fotos.append((os.path.relpath(ruta, carpeta), os.path.getsize(ruta)))
    fotos.sort(key=lambda x: x[0])
    if max_fotos and max_fotos > 0:
        fotos = fotos[:max_fotos]
    return fotos  # [(ruta_relativa, bytes), ...]


def asignar(fotos, indice, total, estrategia):
    """Devuelve la sublista de fotos que le toca al índice dado."""
    n = len(fotos)
    if estrategia == "block":
        # Reparto en bloques contiguos lo más parejos posible (igual que numpy.array_split)
        base, extra = divmod(n, total)
        inicio = indice * base + min(indice, extra)
        fin = inicio + base + (1 if indice < extra else 0)
        return fotos[inicio:fin]
    if estrategia == "cyclic":
        return [f for i, f in enumerate(fotos) if i % total == indice]
    if estrategia == "lpt":
        # Ordenar por tamaño descendente (desempate por nombre para que sea determinista)
        ordenadas = sorted(fotos, key=lambda f: (-f[1], f[0]))
        heap = [(0, t) for t in range(total)]  # (carga acumulada en bytes, tarea)
        heapq.heapify(heap)
        mias = []
        for foto in ordenadas:
            carga, tarea = heapq.heappop(heap)
            if tarea == indice:
                mias.append(foto)
            heapq.heappush(heap, (carga + foto[1], tarea))
        return mias
    raise ValueError(f"Estrategia desconocida: {estrategia} (usa block, cyclic o lpt)")


# --------------------------------------------------------------------------- pipeline
def escala_grises(rgb):
    rgb = rgb.astype(np.float32)
    return 0.299 * rgb[..., 0] + 0.587 * rgb[..., 1] + 0.114 * rgb[..., 2]


def desenfoque_gaussiano(g):
    """Gaussiano 5x5 separable (kernel binomial 1-4-6-4-1, sigma ~ 1)."""
    k = np.array([1, 4, 6, 4, 1], dtype=np.float32) / 16.0
    h, w = g.shape
    p = np.pad(g, ((0, 0), (2, 2)), mode="edge")
    horiz = sum(k[i] * p[:, i:i + w] for i in range(5))
    p = np.pad(horiz, ((2, 2), (0, 0)), mode="edge")
    return sum(k[i] * p[i:i + h, :] for i in range(5))


def sobel(g):
    p = np.pad(g, 1, mode="edge")
    gx = (p[:-2, 2:] + 2 * p[1:-1, 2:] + p[2:, 2:]) - (p[:-2, :-2] + 2 * p[1:-1, :-2] + p[2:, :-2])
    gy = (p[2:, :-2] + 2 * p[2:, 1:-1] + p[2:, 2:]) - (p[:-2, :-2] + 2 * p[:-2, 1:-1] + p[:-2, 2:])
    return np.hypot(gx, gy)


def umbral(mag):
    """Umbral adaptativo: media + 1.5 desviaciones estándar de la magnitud."""
    t = mag.mean() + 1.5 * mag.std()
    return mag > t


def procesar(ruta):
    with Image.open(ruta) as im:
        im = im.convert("RGB")
        ancho, alto = im.size
        rgb = np.asarray(im)
    bordes = umbral(sobel(desenfoque_gaussiano(escala_grises(rgb))))
    return bordes, ancho, alto


def guardar_miniatura(bordes, destino):
    """Reduce con max-pooling para que los bordes finos sigan visibles en la miniatura."""
    k = max(1, int(np.ceil(max(bordes.shape) / MINIATURA)))
    h, w = (bordes.shape[0] // k) * k, (bordes.shape[1] // k) * k
    reducida = bordes[:h, :w].reshape(h // k, k, w // k, k).max(axis=(1, 3))
    Image.fromarray((reducida * 255).astype(np.uint8)).save(destino)


# --------------------------------------------------------------------------- main
def env_int(nombre, defecto):
    valor = os.environ.get(nombre)
    return int(valor) if valor not in (None, "") else defecto


def main():
    ap = argparse.ArgumentParser(description="Worker de detección de bordes por índice")
    ap.add_argument("--index", type=int, default=env_int("JOB_COMPLETION_INDEX", 0))
    ap.add_argument("--total", type=int, default=env_int("TOTAL_TASKS", 1))
    ap.add_argument("--strategy", default=os.environ.get("STRATEGY", "block"))
    ap.add_argument("--input", default=os.environ.get("INPUT_DIR", "/data/entrada"))
    ap.add_argument("--output", default=os.environ.get("OUTPUT_DIR", "/data/salida/local"))
    ap.add_argument("--max-photos", type=int, default=env_int("MAX_PHOTOS", 0))
    ap.add_argument("--save-edges", type=int, default=env_int("SAVE_EDGES", 0))
    ap.add_argument("--fail-index", type=int, default=env_int("FAIL_INDEX", -1))
    a = ap.parse_args()

    if not 0 <= a.index < a.total:
        sys.exit(f"Índice {a.index} fuera de rango para {a.total} tareas")

    os.makedirs(a.output, exist_ok=True)
    t_inicio = time.perf_counter()
    inicio_iso = datetime.now(timezone.utc).isoformat()

    # Prueba de tolerancia a fallos: el índice FAIL_INDEX falla solo en su primer intento.
    # La marca vive en el volumen compartido, así el reintento ya no falla.
    if a.index == a.fail_index:
        marca = os.path.join(a.output, f".fallo-{a.index:04d}")
        if not os.path.exists(marca):
            open(marca, "w").close()
            print(f"[índice {a.index}] Fallo provocado a propósito (primer intento). Saliendo con código 1.",
                  flush=True)
            sys.exit(1)
        print(f"[índice {a.index}] Reintento después del fallo provocado: continúa normal.", flush=True)

    # 1) Listar
    t0 = time.perf_counter()
    fotos = listar_fotos(a.input, a.max_photos)
    list_seconds = time.perf_counter() - t0
    if not fotos:
        sys.exit(f"No se encontraron fotos en {a.input}")

    # 2) Repartir
    mias = asignar(fotos, a.index, a.total, a.strategy)

    dir_bordes = os.path.join(a.output, "bordes")
    if a.save_edges:
        os.makedirs(dir_bordes, exist_ok=True)

    # 3) Procesar
    filas, errores = [], 0
    t_comp = time.perf_counter()
    for rel, tam in mias:
        t = time.perf_counter()
        try:
            bordes, ancho, alto = procesar(os.path.join(a.input, rel))
            ms = (time.perf_counter() - t) * 1000
            proporcion = float(bordes.mean())
            if a.save_edges:
                nombre = os.path.splitext(rel.replace(os.sep, "__"))[0] + ".png"
                guardar_miniatura(bordes, os.path.join(dir_bordes, nombre))
            filas.append([a.index, rel, tam, ancho, alto, round(ancho * alto / 1e6, 4),
                          round(ms, 2), round(proporcion, 5), "ok"])
        except Exception as e:  # un archivo dañado no detiene al pod
            errores += 1
            ms = (time.perf_counter() - t) * 1000
            print(f"[índice {a.index}] ERROR en {rel}: {e}", flush=True)
            filas.append([a.index, rel, tam, "", "", "", round(ms, 2), "", f"error: {e}"])
    compute_seconds = time.perf_counter() - t_comp

    # 4) Escribir resultados parciales
    with open(os.path.join(a.output, f"part-{a.index:04d}.csv"), "w", newline="") as f:
        w = csv.writer(f)
        w.writerow(["indice", "foto", "bytes", "ancho", "alto", "megapixeles",
                    "milisegundos", "proporcion_bordes", "estado"])
        w.writerows(filas)

    resumen = {
        "indice": a.index,
        "total_tareas": a.total,
        "estrategia": a.strategy,
        "nodo": os.environ.get("NODE_NAME", socket.gethostname()),
        "pod": os.environ.get("POD_NAME", socket.gethostname()),
        "fotos_totales": len(fotos),
        "fotos_asignadas": len(mias),
        "bytes_asignados": sum(t for _, t in mias),
        "errores": errores,
        "list_seconds": round(list_seconds, 4),
        "compute_seconds": round(compute_seconds, 4),
        "total_seconds": round(time.perf_counter() - t_inicio, 4),
        "inicio": inicio_iso,
        "fin": datetime.now(timezone.utc).isoformat(),
    }
    with open(os.path.join(a.output, f"part-{a.index:04d}.json"), "w") as f:
        json.dump(resumen, f, indent=2, ensure_ascii=False)

    print(f"[índice {a.index}] {len(mias)} fotos, cómputo {compute_seconds:.2f} s, "
          f"nodo {resumen['nodo']}, errores {errores}", flush=True)


if __name__ == "__main__":
    main()
