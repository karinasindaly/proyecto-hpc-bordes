#!/usr/bin/env python3
"""
Version PARALELA 1 - MEMORIA COMPARTIDA (un solo nodo, varios procesos).

Usa multiprocessing.Pool con p procesos. Se usan procesos y no hilos porque el calculo
es CPU-bound y el GIL de Python impide que varios hilos ejecuten codigo Python a la vez.

Reparto de trabajo: las fotos se ordenan de mayor a menor tamano de archivo y se entregan
con imap_unordered(chunksize=1). Cada proceso pide una foto nueva en cuanto termina la
anterior (reparto dinamico, parecido a LPT), lo que reduce el desbalance de carga.

Uso:
    python3 paralelo_multiprocessing/bordes_multiprocessing.py -p 4 --input datos/entrada
"""
import argparse
import os
import sys
import time
from functools import partial
from multiprocessing import Pool

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "secuencial"))
from bordes_secuencial import procesar_foto, guardar_csv, listar_fotos  # noqa: E402


def ejecutar_multiprocessing(entrada, procesos, max_fotos=0):
    fotos = listar_fotos(entrada, max_fotos)
    # mayor a menor: las fotos pesadas se reparten primero (evita que una quede al final)
    orden = [rel for rel, _ in sorted(fotos, key=lambda f: (-f[1], f[0]))]
    t0 = time.perf_counter()
    with Pool(processes=procesos) as pool:
        filas = list(pool.imap_unordered(partial(procesar_foto, entrada), orden, chunksize=1))
    return filas, time.perf_counter() - t0


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("-p", "--procesos", type=int, default=os.cpu_count())
    ap.add_argument("--input", default="datos/entrada")
    ap.add_argument("--salida", default="")
    ap.add_argument("--max-fotos", type=int, default=0)
    a = ap.parse_args()
    filas, t = ejecutar_multiprocessing(a.input, a.procesos, a.max_fotos)
    destino = a.salida or f"resultados/ep0203/multiprocessing_p{a.procesos}.csv"
    guardar_csv(filas, destino)
    print(f"Multiprocessing p={a.procesos}: {len(filas)} fotos en {t:.2f} s -> {destino}")
