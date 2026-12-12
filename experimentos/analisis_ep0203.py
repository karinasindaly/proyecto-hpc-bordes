#!/usr/bin/env python3
"""
Analisis del EP.02.03: compara los dos modelos de paralelismo contra la version secuencial.

  Modelo 1 - memoria compartida : multiprocessing (resultados/ep0203/tiempos_local.csv)
  Modelo 2 - memoria distribuida: Job indexado de Kubernetes en kind (resultados/tiempos.csv)

Metricas: T(p) media y desviacion estandar, S(p) = T(1)/T(p), E(p) = S(p)/p y
fraccion paralela f estimada con la Ley de Amdahl:  S = 1 / ((1-f) + f/p)  ->  f = (1 - 1/S) / (1 - 1/p)
Tambien verifica la correctitud de Kubernetes contra la referencia secuencial.
"""
import csv
import glob
import os
import statistics as st

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt  # noqa: E402

RAIZ = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
R = os.path.join(RAIZ, "resultados")
OUT = os.path.join(R, "ep0203")


def f_amdahl(S, p):
    return (1 - 1 / S) / (1 - 1 / p) if p > 1 else None


def ajustar_f(ps, Ss):
    """f que mejor ajusta todos los puntos (minimos cuadrados por busqueda fina)."""
    mejor, err = 0, 1e18
    for i in range(0, 10001):
        f = i / 10000
        e = sum((S - 1 / ((1 - f) + f / p)) ** 2 for p, S in zip(ps, Ss))
        if e < err:
            mejor, err = f, e
    return mejor


# ---------------- Modelo 1: multiprocessing
loc = list(csv.DictReader(open(os.path.join(OUT, "tiempos_local.csv"))))
seq = [float(r["tiempo_s"]) for r in loc if r["version"] == "secuencial"]
T1 = st.mean(seq)
mp = {}
for r in loc:
    if r["version"] == "multiprocessing":
        mp.setdefault(int(r["procesos"]), []).append(float(r["tiempo_s"]))
todo_correcto = all(r["coincide_con_secuencial"] == "True" for r in loc)

filas = []
filas.append(["Secuencial", 1, T1, st.stdev(seq), 1.0, 1.0, None])
ps_mp, S_mp = [], []
for p in sorted(mp):
    T = st.mean(mp[p]); S = T1 / T; E = S / p
    filas.append(["Multiprocessing", p, T, st.stdev(mp[p]), S, E, f_amdahl(S, p)])
    ps_mp.append(p); S_mp.append(S)
f_mp = ajustar_f([p for p in ps_mp if p <= 4], [S for p, S in zip(ps_mp, S_mp) if p <= 4])

# ---------------- Modelo 2: Kubernetes (estrategia ciclica, la de mejor resultado)
k8 = [r for r in csv.DictReader(open(os.path.join(R, "tiempos.csv"))) if r["estrategia"] == "cyclic"]
kt = {}
for r in k8:
    kt.setdefault(int(r["parallelism"]), []).append(float(r["T_segundos"]))
K1 = st.mean(kt[1])
ps_k, S_k = [], []
for p in sorted(kt):
    T = st.mean(kt[p]); S = K1 / T; E = S / p
    filas.append(["Kubernetes (cyclic)", p, T, st.stdev(kt[p]), S, E, f_amdahl(S, p)])
    ps_k.append(p); S_k.append(S)
f_k = ajustar_f(ps_k, S_k)

# ---------------- Correctitud de Kubernetes vs secuencial (proporcion de bordes por foto)
ref = {os.path.basename(r["foto"]): float(r["proporcion_bordes"])
       for r in csv.DictReader(open(os.path.join(OUT, "ref_secuencial.csv")))}
dif_max, comparadas = 0.0, 0
for f in glob.glob(os.path.join(R, "summaries", "*.resultados.csv")):
    for r in csv.DictReader(open(f)):
        if r["estado"] == "ok":
            d = abs(float(r["proporcion_bordes"]) - ref[os.path.basename(r["foto"])])
            dif_max = max(dif_max, d); comparadas += 1

# ---------------- Tabla
with open(os.path.join(OUT, "tabla_ep0203.md"), "w") as fh:
    fh.write("| Modelo | p | T(p) media [s] | desv. [s] | S(p) | E(p) | f (Amdahl) |\n|---|---|---|---|---|---|---|\n")
    for m, p, T, d, S, E, f in filas:
        fh.write(f"| {m} | {p} | {T:.2f} | {d:.2f} | {S:.2f} | {E:.2f} | {'—' if f is None else f'{f:.3f}'} |\n")
    fh.write(f"\nf ajustada (multiprocessing, p<=4 nucleos fisicos visibles): **{f_mp:.3f}**  \n")
    fh.write(f"f ajustada (Kubernetes, p=1..8): **{f_k:.3f}**  \n")
    fh.write(f"Multiprocessing: todas las corridas tienen la misma huella MD5 que la secuencial: **{todo_correcto}**  \n")
    fh.write(f"Kubernetes: {comparadas} fotos comparadas, diferencia maxima en proporcion de bordes: **{dif_max:.5f}**\n")
print(open(os.path.join(OUT, "tabla_ep0203.md")).read())

# ---------------- Graficas
fig, ax = plt.subplots(1, 3, figsize=(16, 4.6))
pmp = sorted(mp); pk = sorted(kt)
ax[0].errorbar(pmp, [st.mean(mp[p]) for p in pmp], yerr=[st.stdev(mp[p]) for p in pmp], fmt="o-", color="#1F3366", capsize=4, label="Multiprocessing (memoria compartida)")
ax[0].axhline(T1, color="#C8102E", ls="--", label=f"Secuencial ({T1:.1f} s)")
ax0b = ax[0].twinx()
ax0b.errorbar(pk, [st.mean(kt[p]) for p in pk], yerr=[st.stdev(kt[p]) for p in pk], fmt="s-", color="#2E8B57", capsize=4, label="Kubernetes (eje derecho)")
ax0b.set_ylabel("Tiempo Kubernetes [s]", color="#2E8B57")
ax[0].set(title="Tiempo vs numero de nucleos", xlabel="Procesos / pods en paralelo (p)", ylabel="Tiempo multiprocessing [s]", xticks=[1, 2, 4, 8])
h1, l1 = ax[0].get_legend_handles_labels(); h2, l2 = ax0b.get_legend_handles_labels()
ax[0].legend(h1 + h2, l1 + l2, fontsize=8)
xs = [1, 2, 4, 8]
ax[1].plot(xs, xs, ":", color="gray", label="Ideal (lineal)")
ax[1].plot(ps_mp, S_mp, "o-", color="#1F3366", label="Multiprocessing (real)")
ax[1].plot(ps_k, S_k, "s-", color="#2E8B57", label="Kubernetes (real)")
xx = [1 + i * 0.1 for i in range(71)]
ax[1].plot(xx, [1 / ((1 - f_mp) + f_mp / x) for x in xx], "--", color="#1F3366", alpha=.5, label=f"Amdahl f={f_mp:.2f}")
ax[1].plot(xx, [1 / ((1 - f_k) + f_k / x) for x in xx], "--", color="#2E8B57", alpha=.5, label=f"Amdahl f={f_k:.2f}")
ax[1].set(title="Speedup real vs ideal", xlabel="p", ylabel="S(p) = T(1)/T(p)", xticks=xs)
ax[1].legend(fontsize=8)
w = 0.38
ax[2].bar([i - w / 2 for i in range(len(xs))], [T1 / st.mean(mp[p]) / p for p in xs], w, color="#1F3366", label="Multiprocessing")
ax[2].bar([i + w / 2 for i in range(len(xs))], [K1 / st.mean(kt[p]) / p for p in xs], w, color="#2E8B57", label="Kubernetes")
ax[2].axhline(1, color="gray", ls=":")
ax[2].set(title="Eficiencia E(p) = S(p)/p", xticks=range(len(xs)), xticklabels=[str(x) for x in xs], xlabel="p", ylim=(0, 1.15))
ax[2].legend(fontsize=8)
plt.tight_layout()
plt.savefig(os.path.join(OUT, "graficas_ep0203.png"), dpi=150)
print("Graficas -> resultados/ep0203/graficas_ep0203.png")
