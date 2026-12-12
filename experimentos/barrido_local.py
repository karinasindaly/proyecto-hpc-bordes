#!/usr/bin/env python3
"""
Barrido de experimentos en un solo equipo:
  - version secuencial: 3 repeticiones
  - multiprocessing con p = 1, 2, 4, 8 procesos: 3 repeticiones cada uno
Cada corrida se verifica contra la referencia secuencial (misma huella MD5 por foto).
Resultado: resultados/ep0203/tiempos_local.csv
"""
import csv
import os
import platform
import sys

RAIZ = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
sys.path.insert(0, os.path.join(RAIZ, "secuencial"))
sys.path.insert(0, os.path.join(RAIZ, "paralelo_multiprocessing"))
from bordes_secuencial import ejecutar_secuencial, guardar_csv  # noqa: E402
from bordes_multiprocessing import ejecutar_multiprocessing  # noqa: E402

ENTRADA = os.path.join(RAIZ, "datos", "entrada")
SALIDA = os.path.join(RAIZ, "resultados", "ep0203")
REPS = 3
PROCESOS = [1, 2, 4, 8]


def huellas(filas):
    return {f[0]: f[4] for f in filas}


def main():
    # Uso opcional por partes:  python3 experimentos/barrido_local.py secuencial | <p>
    # (cada parte agrega sus filas a tiempos_local.csv; sin argumentos corre todo)
    if len(sys.argv) > 1:
        return por_partes(sys.argv[1])
    os.makedirs(SALIDA, exist_ok=True)
    print(f"CPU logicos visibles: {os.cpu_count()} | Python {platform.python_version()}", flush=True)
    registros, referencia = [], None
    for rep in range(1, REPS + 1):
        filas, t = ejecutar_secuencial(ENTRADA)
        if referencia is None:
            referencia = huellas(filas)
            guardar_csv(filas, os.path.join(SALIDA, "ref_secuencial.csv"))
        ok = huellas(filas) == referencia
        registros.append(["secuencial", 1, rep, round(t, 3), len(filas), ok])
        print(f"secuencial          rep {rep}: {t:7.2f} s  correcto={ok}", flush=True)
    for p in PROCESOS:
        for rep in range(1, REPS + 1):
            filas, t = ejecutar_multiprocessing(ENTRADA, p)
            ok = huellas(filas) == referencia
            if rep == 1:
                guardar_csv(filas, os.path.join(SALIDA, f"multiprocessing_p{p}.csv"))
            registros.append(["multiprocessing", p, rep, round(t, 3), len(filas), ok])
            print(f"multiprocessing p={p} rep {rep}: {t:7.2f} s  correcto={ok}", flush=True)
    with open(os.path.join(SALIDA, "tiempos_local.csv"), "w", newline="") as f:
        w = csv.writer(f)
        w.writerow(["version", "procesos", "repeticion", "tiempo_s", "fotos", "coincide_con_secuencial"])
        w.writerows(registros)
    print("Listo -> resultados/ep0203/tiempos_local.csv", flush=True)


def por_partes(cual):
    os.makedirs(SALIDA, exist_ok=True)
    destino = os.path.join(SALIDA, "tiempos_local.csv")
    ref_csv = os.path.join(SALIDA, "ref_secuencial.csv")
    nuevo = not os.path.exists(destino)
    registros = []
    if cual == "secuencial":
        for rep in range(1, REPS + 1):
            filas, t = ejecutar_secuencial(ENTRADA)
            if rep == 1:
                guardar_csv(filas, ref_csv)
            ref = {r.split(",")[0]: r.split(",")[4] for r in open(ref_csv).read().splitlines()[1:]}
            ok = huellas(filas) == ref
            registros.append(["secuencial", 1, rep, round(t, 3), len(filas), ok])
            print(f"secuencial          rep {rep}: {t:7.2f} s  correcto={ok}", flush=True)
    else:
        p = int(cual)
        ref = {r.split(",")[0]: r.split(",")[4] for r in open(ref_csv).read().splitlines()[1:]}
        for rep in range(1, REPS + 1):
            filas, t = ejecutar_multiprocessing(ENTRADA, p)
            ok = huellas(filas) == ref
            if rep == 1:
                guardar_csv(filas, os.path.join(SALIDA, f"multiprocessing_p{p}.csv"))
            registros.append(["multiprocessing", p, rep, round(t, 3), len(filas), ok])
            print(f"multiprocessing p={p} rep {rep}: {t:7.2f} s  correcto={ok}", flush=True)
    with open(destino, "a", newline="") as f:
        w = csv.writer(f)
        if nuevo:
            w.writerow(["version", "procesos", "repeticion", "tiempo_s", "fotos", "coincide_con_secuencial"])
        w.writerows(registros)


if __name__ == "__main__":
    main()
