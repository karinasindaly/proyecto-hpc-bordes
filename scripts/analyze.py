#!/usr/bin/env python3
"""
analyze.py — Análisis de rendimiento a partir de resultados/tiempos.csv

Calcula, por estrategia y paralelismo (promedio de las repeticiones):
    T(p)  tiempo de pared del Job
    S(p) = T(1) / T(p)                       speedup
    E(p) = S(p) / p                          eficiencia
    f    = (1/S(p) - 1/p) / (1 - 1/p)        fracción serial estimada (Amdahl, p > 1)
    I    = max(t_i) / mean(t_i)              desbalance de carga

Genera en resultados/:
    tabla_rendimiento.csv / tabla_rendimiento.md
    grafica_speedup.png      speedup vs p (con la línea ideal)
    grafica_eficiencia.png   eficiencia vs p
    grafica_desbalance.png   desbalance I por estrategia y p
    costo_por_foto.png + correlaciones.md  (tamaño de archivo vs megapíxeles vs milisegundos)

Uso: python3 scripts/analyze.py [--tiempos resultados/tiempos.csv]
"""
import argparse
import csv
import glob
import os
from collections import defaultdict

import numpy as np
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt

RAIZ = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RES = os.path.join(RAIZ, "resultados")
ORDEN = ["block", "cyclic", "lpt"]
COLORES = {"block": "#2a6fdb", "cyclic": "#e8871e", "lpt": "#2a9d5c"}


def leer_tiempos(ruta):
    datos = defaultdict(lambda: {"T": [], "I": [], "list": []})
    dataset = ""
    with open(ruta, newline="") as f:
        for fila in csv.DictReader(f):
            clave = (fila["estrategia"], int(fila["parallelism"]))
            datos[clave]["T"].append(float(fila["T_segundos"]))
            datos[clave]["I"].append(float(fila["desbalance_I"]))
            datos[clave]["list"].append(float(fila["list_seconds_promedio"]))
            dataset = fila.get("dataset", dataset)
    return datos, dataset


def tabla(datos):
    filas = []
    for est in ORDEN:
        ps = sorted(p for (e, p) in datos if e == est)
        if 1 not in ps:
            continue
        t1 = np.mean(datos[(est, 1)]["T"])
        for p in ps:
            d = datos[(est, p)]
            tp, sd = np.mean(d["T"]), np.std(d["T"], ddof=1) if len(d["T"]) > 1 else 0.0
            s = t1 / tp
            e = s / p
            f = (1 / s - 1 / p) / (1 - 1 / p) if p > 1 else float("nan")
            filas.append({"estrategia": est, "p": p, "reps": len(d["T"]),
                          "T_prom_s": tp, "T_desv_s": sd, "S": s, "E": e, "f": f,
                          "I_prom": np.mean(d["I"]), "list_s": np.mean(d["list"])})
    return filas


def guardar_tabla(filas):
    campos = ["estrategia", "p", "reps", "T_prom_s", "T_desv_s", "S", "E", "f", "I_prom", "list_s"]
    with open(os.path.join(RES, "tabla_rendimiento.csv"), "w", newline="") as fh:
        w = csv.DictWriter(fh, fieldnames=campos)
        w.writeheader()
        for r in filas:
            w.writerow({k: (round(v, 4) if isinstance(v, float) else v) for k, v in r.items()})

    lineas = ["| Estrategia | p | T(p) [s] | desv. [s] | S(p) | E(p) | f | I |",
              "|---|---|---|---|---|---|---|---|"]
    for r in filas:
        f = "—" if np.isnan(r["f"]) else f"{r['f']:.3f}"
        lineas.append(f"| {r['estrategia']} | {r['p']} | {r['T_prom_s']:.1f} | {r['T_desv_s']:.1f} | "
                      f"{r['S']:.2f} | {r['E']:.2f} | {f} | {r['I_prom']:.2f} |")
    with open(os.path.join(RES, "tabla_rendimiento.md"), "w") as fh:
        fh.write("\n".join(lineas) + "\n")
    print("\n".join(lineas))


def graficas(filas, dataset):
    sufijo = f" — {dataset}" if dataset else ""
    ps_todos = sorted({r["p"] for r in filas})

    # Speedup
    fig, ax = plt.subplots(figsize=(6.5, 4.5))
    ax.plot(ps_todos, ps_todos, "k--", lw=1, label="Ideal (S = p)")
    for est in ORDEN:
        rs = [r for r in filas if r["estrategia"] == est]
        if rs:
            ax.plot([r["p"] for r in rs], [r["S"] for r in rs], "o-", color=COLORES[est], label=est)
    ax.set_xlabel("Pods en paralelo, p")
    ax.set_ylabel("Speedup S(p) = T(1) / T(p)  [adimensional]")
    ax.set_title("Speedup por estrategia" + sufijo)
    ax.set_xticks(ps_todos)
    ax.grid(alpha=.3)
    ax.legend()
    fig.tight_layout()
    fig.savefig(os.path.join(RES, "grafica_speedup.png"), dpi=150)
    plt.close(fig)

    # Eficiencia
    fig, ax = plt.subplots(figsize=(6.5, 4.5))
    ax.axhline(1, color="k", ls="--", lw=1, label="Ideal (E = 1)")
    for est in ORDEN:
        rs = [r for r in filas if r["estrategia"] == est]
        if rs:
            ax.plot([r["p"] for r in rs], [r["E"] for r in rs], "o-", color=COLORES[est], label=est)
    ax.set_xlabel("Pods en paralelo, p")
    ax.set_ylabel("Eficiencia E(p) = S(p) / p  [adimensional]")
    ax.set_title("Eficiencia por estrategia" + sufijo)
    ax.set_xticks(ps_todos)
    ax.set_ylim(0, 1.15)
    ax.grid(alpha=.3)
    ax.legend()
    fig.tight_layout()
    fig.savefig(os.path.join(RES, "grafica_eficiencia.png"), dpi=150)
    plt.close(fig)

    # Desbalance
    fig, ax = plt.subplots(figsize=(6.5, 4.5))
    ancho = 0.25
    x = np.arange(len(ps_todos))
    for k, est in enumerate(ORDEN):
        mapa = {r["p"]: r["I_prom"] for r in filas if r["estrategia"] == est}
        ax.bar(x + (k - 1) * ancho, [mapa.get(p, 0) for p in ps_todos], ancho,
               color=COLORES[est], label=est)
    ax.axhline(1, color="k", ls="--", lw=1)
    ax.set_xticks(x, [str(p) for p in ps_todos])
    ax.set_xlabel("Pods en paralelo, p")
    ax.set_ylabel("Desbalance I = max(t_i) / promedio(t_i)")
    ax.set_title("Desbalance de carga (16 tareas)" + sufijo)
    ax.grid(alpha=.3, axis="y")
    ax.legend()
    fig.tight_layout()
    fig.savefig(os.path.join(RES, "grafica_desbalance.png"), dpi=150)
    plt.close(fig)


def costo_por_foto():
    """Pregunta 2: ¿el tamaño del archivo predice el costo? Usa todos los resultados.csv del barrido."""
    archivos = glob.glob(os.path.join(RES, "summaries", "*.resultados.csv"))
    if not archivos:
        return
    por_foto = defaultdict(list)
    info = {}
    for ruta in archivos:
        with open(ruta, newline="") as fh:
            for r in csv.DictReader(fh):
                if r["estado"] != "ok":
                    continue
                por_foto[r["foto"]].append(float(r["milisegundos"]))
                info[r["foto"]] = (float(r["bytes"]) / 1e6, float(r["megapixeles"]))
    fotos = sorted(por_foto)
    mb = np.array([info[f][0] for f in fotos])
    mp = np.array([info[f][1] for f in fotos])
    ms = np.array([np.median(por_foto[f]) for f in fotos])

    r_mb = np.corrcoef(mb, ms)[0, 1]
    r_mp = np.corrcoef(mp, ms)[0, 1]

    fig, axs = plt.subplots(1, 2, figsize=(11, 4.3))
    axs[0].scatter(mb, ms, s=14, color="#2a6fdb")
    axs[0].set_xlabel("Tamaño del archivo [MB]")
    axs[0].set_ylabel("Tiempo de procesamiento (mediana) [ms]")
    axs[0].set_title(f"Tamaño de archivo vs tiempo (r = {r_mb:.3f})")
    axs[1].scatter(mp, ms, s=14, color="#2a9d5c")
    axs[1].set_xlabel("Resolución [megapíxeles]")
    axs[1].set_ylabel("Tiempo de procesamiento (mediana) [ms]")
    axs[1].set_title(f"Megapíxeles vs tiempo (r = {r_mp:.3f})")
    for a in axs:
        a.grid(alpha=.3)
    fig.tight_layout()
    fig.savefig(os.path.join(RES, "costo_por_foto.png"), dpi=150)
    plt.close(fig)

    top = sorted(zip(ms, fotos, mb, mp), reverse=True)[:5]
    with open(os.path.join(RES, "correlaciones.md"), "w") as fh:
        fh.write(f"Fotos analizadas: {len(fotos)}\n\n")
        fh.write(f"- Correlación de Pearson tamaño de archivo [MB] vs ms: **r = {r_mb:.3f}**\n")
        fh.write(f"- Correlación de Pearson megapíxeles vs ms: **r = {r_mp:.3f}**\n\n")
        fh.write("Las 5 fotos más costosas:\n\n| Foto | ms (mediana) | MB | MP |\n|---|---|---|---|\n")
        for t, f, b, m in top:
            fh.write(f"| {f} | {t:.0f} | {b:.2f} | {m:.2f} |\n")
    print(f"\nCorrelación MB vs ms: r = {r_mb:.3f} | MP vs ms: r = {r_mp:.3f}")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--tiempos", default=os.path.join(RES, "tiempos.csv"))
    a = ap.parse_args()
    os.makedirs(RES, exist_ok=True)
    datos, dataset = leer_tiempos(a.tiempos)
    filas = tabla(datos)
    guardar_tabla(filas)
    graficas(filas, dataset)
    costo_por_foto()
    print(f"\nArchivos generados en {RES}")


if __name__ == "__main__":
    main()
