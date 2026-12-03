#!/usr/bin/env python3
"""
analyze_cluster.py — Parte 4: comparación kind vs. clúster real y análisis del cuello de botella.

Entradas (se usan las que existan):
    resultados/tiempos.csv                      barrido de kind (proyecto; se usan block y lpt)
    resultados/summaries/*.resultados.csv       milisegundos por foto en kind
    examen/resultados/tiempos-cluster.csv       barrido del clúster real (04-barrido.sh)
    examen/resultados/summaries/*.resultados.csv
    examen/resultados/arranque.csv              arranque con/sin imagen (05-arranque-imagen.sh)
    examen/resultados/monitoreo/                red, almacenamiento, mpstat, iostat (06-cuello-botella.sh)

Calcula por entorno, estrategia y p (promedio de las repeticiones):
    T(p), S(p) = T(1)/T(p), E(p) = S(p)/p, fotos/s = N/T(p), sobrecosto = T(p) - sum_i(t_i)/p

Genera en examen/resultados/:
    tabla_kind_vs_cluster.csv / .md
    grafica_kind_vs_cluster.png   T(p), S(p) y E(p) de kind y del clúster en la misma figura
    grafica_arranque.png          arranque del pod con y sin la imagen
    grafica_monitoreo.png         CPU, iowait, steal y disco del líder durante el Job monitoreado
    analisis.md                   todas las cifras para el reporte

Uso: python3 examen/scripts/analyze_cluster.py
"""
import csv
import glob
import json
import os
import re
from collections import defaultdict

import numpy as np
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt

EXAMEN = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RAIZ = os.path.dirname(EXAMEN)
RES_KIND = os.path.join(RAIZ, "resultados")
RES = os.path.join(EXAMEN, "resultados")
MON = os.path.join(RES, "monitoreo")
ESTRATEGIAS = ["block", "lpt"]
COLORES = {"block": "#2a6fdb", "lpt": "#2a9d5c"}
def _nube():
    try:
        with open(os.path.join(EXAMEN, "config.env"), encoding="utf-8") as f:
            for linea in f:
                if linea.startswith("NUBE="):
                    return {"aws": "AWS", "azure": "Azure"}.get(linea.split("=")[1].split()[0].strip('"'), "nube")
    except OSError:
        pass
    return "nube"


NUBE = _nube()
ENTORNOS = {"kind": "kind (1 laptop)", "cluster": f"clúster real ({NUBE})"}
ESTILO = {"kind": "--", "cluster": "-"}
MARCA = {"kind": "o", "cluster": "s"}


# --------------------------------------------------------------------------- lectura
def leer_tiempos(ruta):
    datos = defaultdict(lambda: defaultdict(list))
    if not os.path.exists(ruta):
        return datos
    with open(ruta, newline="") as f:
        for fila in csv.DictReader(f):
            if fila["estrategia"] not in ESTRATEGIAS:
                continue
            d = datos[(fila["estrategia"], int(fila["parallelism"]))]
            d["T"].append(float(fila["T_segundos"]))
            d["Cprom"].append(float(fila["compute_promedio_s"]))
            d["I"].append(float(fila["desbalance_I"]))
            d["list"].append(float(fila["list_seconds_promedio"]))
            if fila.get("nucleos_cluster"):
                d["nucleos"].append(int(fila["nucleos_cluster"]))
    return datos


def ms_por_megapixel(carpeta):
    """Milisegundos por megapíxel de cada foto (velocidad de un núcleo, lectura incluida)."""
    v = []
    for ruta in glob.glob(os.path.join(carpeta, "summaries", "*.resultados.csv")):
        with open(ruta, newline="") as f:
            for fila in csv.DictReader(f):
                if fila["estado"] == "ok" and fila["megapixeles"]:
                    v.append(float(fila["milisegundos"]) / float(fila["megapixeles"]))
    return np.array(v)


def fotos_totales():
    for ruta in (os.path.join(RES, "demo_summary.json"), os.path.join(MON, "job-summary.json")):
        if os.path.exists(ruta):
            with open(ruta) as f:
                return json.load(f)["fotos_procesadas"]
    return 100  # DIV2K validación


def tabla(datos, entorno, n_fotos):
    filas = []
    for est in ESTRATEGIAS:
        ps = sorted(p for (e, p) in datos if e == est)
        if 1 not in ps:
            continue
        t1 = np.mean(datos[(est, 1)]["T"])
        for p in ps:
            d = datos[(est, p)]
            tp = float(np.mean(d["T"]))
            s = t1 / tp
            filas.append({
                "entorno": entorno, "estrategia": est, "p": p, "n": len(d["T"]),
                "T": tp, "desv": float(np.std(d["T"], ddof=1)) if len(d["T"]) > 1 else 0.0,
                "S": s, "E": s / p, "fotos_s": n_fotos / tp,
                # lo que sobra respecto a repartir el cómputo perfecto entre p pods (16 tareas)
                "sobrecosto": tp - 16 * float(np.mean(d["Cprom"])) / min(p, 16), "I": float(np.mean(d["I"])),
                "list": float(np.mean(d["list"])),
            })
    return filas


# --------------------------------------------------------------------------- monitoreo
def leer_tabla_sysstat(ruta, primera_col):
    """Lee la salida de mpstat/iostat (S_TIME_FORMAT=ISO, LC_ALL=C) en una lista de dicts."""
    filas, cols = [], None
    if not os.path.exists(ruta):
        return filas
    with open(ruta) as f:
        for linea in f:
            t = linea.split()
            if not t or t[0].startswith(("Average", "Media")):
                continue
            if primera_col in t:                         # encabezado
                cols = t[t.index(primera_col):]
                continue
            if cols and len(t) >= len(cols):
                valores = t[len(t) - len(cols):]
                fila = dict(zip(cols, valores))
                filas.append(fila)
    return filas


def resumen_monitoreo():
    r = {"nodos": {}, "lider": None, "red": [], "almacenamiento": [], "job": None}
    if not os.path.isdir(MON):
        return r
    if os.path.exists(os.path.join(MON, "job.json")):
        with open(os.path.join(MON, "job.json")) as f:
            r["job"] = json.load(f)
        r["lider"] = r["job"]["lider"]
    if os.path.exists(os.path.join(MON, "job-summary.json")):
        with open(os.path.join(MON, "job-summary.json")) as f:
            r["job_summary"] = json.load(f)
    for ruta in sorted(glob.glob(os.path.join(MON, "mpstat-*.txt"))):
        nodo = os.path.basename(ruta)[len("mpstat-"):-4]
        filas = [f for f in leer_tabla_sysstat(ruta, "CPU") if f.get("CPU") == "all"]
        if not filas:
            continue
        num = lambda k: np.array([float(f[k]) for f in filas if k in f])
        usr, sis = num("%usr"), num("%sys")
        ocupado = usr + sis
        activo = ocupado > 20       # solo los intervalos en que el nodo estaba trabajando
        sel = lambda a: a[activo] if activo.any() else a
        r["nodos"][nodo] = {
            "serie_cpu": ocupado, "serie_iowait": num("%iowait"), "serie_steal": num("%steal"),
            "cpu": float(np.mean(sel(ocupado))), "iowait": float(np.mean(sel(num("%iowait")))),
            "steal": float(np.mean(sel(num("%steal")))), "muestras": len(filas),
        }
    if r["lider"]:
        filas = leer_tabla_sysstat(os.path.join(MON, f"iostat-{r['lider']}.txt"), "Device")
        disco = defaultdict(list)
        for f in filas:
            if f["Device"].startswith(("loop", "sr")):
                continue
            disco[f["Device"]].append((float(f.get("%util", 0)), float(f.get("rkB/s", 0))))
        if disco:   # el disco con más lectura es el que sirve el NFS
            dev = max(disco, key=lambda k: sum(x[1] for x in disco[k]))
            util = np.array([x[0] for x in disco[dev]])
            rkb = np.array([x[1] for x in disco[dev]])
            r["disco_lider"] = {"device": dev, "util_max": float(util.max()), "util_prom": float(util.mean()),
                                "lectura_max_mb_s": float(rkb.max() / 1000), "serie_util": util}
    for nombre in ("red", "almacenamiento"):
        ruta = os.path.join(MON, f"{nombre}.csv")
        if os.path.exists(ruta):
            with open(ruta, newline="") as f:
                r[nombre] = list(csv.DictReader(f))
    return r


# --------------------------------------------------------------------------- gráficas
def grafica_comparativa(filas):
    fig, ax = plt.subplots(1, 3, figsize=(15, 4.6))
    pmax = max(f["p"] for f in filas)
    for entorno in ENTORNOS:
        for est in ESTRATEGIAS:
            sub = sorted((f for f in filas if f["entorno"] == entorno and f["estrategia"] == est),
                         key=lambda f: f["p"])
            if not sub:
                continue
            p = [f["p"] for f in sub]
            kw = dict(color=COLORES[est], linestyle=ESTILO[entorno], marker=MARCA[entorno],
                      label=f"{ENTORNOS[entorno]} · {est}")
            ax[0].errorbar(p, [f["T"] for f in sub], yerr=[f["desv"] for f in sub], capsize=3, **kw)
            ax[1].plot(p, [f["S"] for f in sub], **kw)
            ax[2].plot(p, [f["E"] for f in sub], **kw)
    xs = np.arange(1, pmax + 1)
    ax[1].plot(xs, xs, color="#999", linewidth=1, linestyle=":", label="ideal S = p")
    ax[2].axhline(1, color="#999", linewidth=1, linestyle=":")
    titulos = ["Tiempo de pared T(p)", "Speedup S(p) = T(1)/T(p)", "Eficiencia E(p) = S(p)/p"]
    ejes_y = ["segundos", "S(p)", "E(p)"]
    for a, t, y in zip(ax, titulos, ejes_y):
        a.set_title(t)
        a.set_xlabel("parallelism p")
        a.set_ylabel(y)
        a.set_xticks(sorted({f["p"] for f in filas}))
        a.grid(alpha=0.3)
    ax[2].set_ylim(0, 1.1)
    ax[0].legend(fontsize=8)
    fig.suptitle(f"kind (línea punteada) vs. clúster real en {NUBE} (línea continua) — DIV2K, 16 tareas")
    fig.tight_layout()
    fig.savefig(os.path.join(RES, "grafica_kind_vs_cluster.png"), dpi=150)
    plt.close(fig)


def grafica_arranque(ruta):
    with open(ruta, newline="") as f:
        filas = list(csv.DictReader(f))
    nodos = sorted({f["nodo"] for f in filas})
    prom = {(n, t): np.mean([float(f["arranque_s"]) for f in filas if f["nodo"] == n and f["tipo"] == t])
            for n in nodos for t in ("fria", "caliente")}
    x = np.arange(len(nodos))
    fig, ax = plt.subplots(figsize=(7, 4))
    ax.bar(x - 0.2, [prom[(n, "fria")] for n in nodos], 0.4, label="sin imagen (primera corrida)", color="#c0392b")
    ax.bar(x + 0.2, [prom[(n, "caliente")] for n in nodos], 0.4, label="con imagen", color="#2a9d5c")
    ax.set_xticks(x)
    ax.set_xticklabels(nodos)
    ax.set_ylabel("segundos (asignación → contenedor iniciado)")
    ax.set_title("Arranque de un pod con y sin la imagen descargada")
    ax.legend()
    ax.grid(axis="y", alpha=0.3)
    fig.tight_layout()
    fig.savefig(os.path.join(RES, "grafica_arranque.png"), dpi=150)
    plt.close(fig)
    return filas, prom, nodos


def grafica_monitoreo(m):
    if not m["nodos"]:
        return
    fig, ax = plt.subplots(1, 2, figsize=(13, 4))
    for nodo, d in m["nodos"].items():
        t = np.arange(len(d["serie_cpu"])) * 2
        ax[0].plot(t, d["serie_cpu"], label=f"{nodo} CPU ocupada")
        if d["serie_steal"].size and d["serie_steal"].max() > 1:
            ax[0].plot(t, d["serie_steal"], linestyle=":", label=f"{nodo} steal")
    ax[0].set_title("CPU por nodo durante el Job (mpstat, cada 2 s)")
    ax[0].set_xlabel("segundos")
    ax[0].set_ylabel("%")
    ax[0].set_ylim(0, 105)
    ax[0].legend(fontsize=8)
    ax[0].grid(alpha=0.3)
    for nodo, d in m["nodos"].items():
        ax[1].plot(np.arange(len(d["serie_iowait"])) * 2, d["serie_iowait"], label=f"{nodo} iowait")
    if m.get("disco_lider"):
        u = m["disco_lider"]["serie_util"]
        ax[1].plot(np.arange(len(u)) * 2, u, color="k", linewidth=2,
                   label=f"disco del líder %util ({m['disco_lider']['device']})")
    ax[1].set_title("Espera por E/S y uso del disco del líder")
    ax[1].set_xlabel("segundos")
    ax[1].set_ylabel("%")
    ax[1].set_ylim(0, 105)
    ax[1].legend(fontsize=8)
    ax[1].grid(alpha=0.3)
    fig.tight_layout()
    fig.savefig(os.path.join(RES, "grafica_monitoreo.png"), dpi=150)
    plt.close(fig)


# --------------------------------------------------------------------------- reporte
def tabla_md(filas):
    l = ["| Entorno | Estrategia | p | T(p) [s] | desv. [s] | S(p) | E(p) | fotos/s | T − Σtᵢ/p [s] | I |",
         "|---|---|---|---|---|---|---|---|---|---|"]
    for f in filas:
        l.append(f"| {ENTORNOS[f['entorno']]} | {f['estrategia']} | {f['p']} | {f['T']:.1f} | {f['desv']:.1f} | "
                 f"{f['S']:.2f} | {f['E']:.2f} | {f['fotos_s']:.2f} | {f['sobrecosto']:.1f} | {f['I']:.2f} |")
    return l


def main():
    os.makedirs(RES, exist_ok=True)
    n_fotos = fotos_totales()
    kind = leer_tiempos(os.path.join(RES_KIND, "tiempos.csv"))
    clu = leer_tiempos(os.path.join(RES, "tiempos-cluster.csv"))
    filas = tabla(kind, "kind", n_fotos) + tabla(clu, "cluster", n_fotos)
    if not any(f["entorno"] == "cluster" for f in filas):
        raise SystemExit("Falta examen/resultados/tiempos-cluster.csv: corre scripts/cluster/04-barrido.sh")

    with open(os.path.join(RES, "tabla_kind_vs_cluster.csv"), "w", newline="") as f:
        w = csv.DictWriter(f, fieldnames=list(filas[0].keys()))
        w.writeheader()
        w.writerows({k: (round(v, 4) if isinstance(v, float) else v) for k, v in fila.items()} for fila in filas)
    grafica_comparativa(filas)

    md = ["# Análisis: kind vs. clúster real", "",
          f"Dataset DIV2K validación ({n_fotos} fotos 2K), 16 tareas, 3 repeticiones por punto. "
          "S y E de cada entorno se calculan contra su propio T(1).", "",
          "## T(p), S(p) y E(p)", ""] + tabla_md(filas) + [
          "", "![kind vs clúster](grafica_kind_vs_cluster.png)", "",
          "`T − Σtᵢ/p` es lo que tarda el Job por encima de un reparto perfecto del cómputo entre p pods: "
          "desbalance, programar pods, arrancar contenedores, montar el volumen y listar la carpeta.", ""]

    # Throughput
    mejor = {e: max((f for f in filas if f["entorno"] == e), key=lambda f: f["fotos_s"], default=None)
             for e in ENTORNOS}
    md += ["## ¿Cuántas fotos por segundo?", ""]
    for e, f in mejor.items():
        if f:
            md.append(f"- **{ENTORNOS[e]}**: máximo {f['fotos_s']:.2f} fotos/s "
                      f"({f['estrategia']}, p = {f['p']}, T = {f['T']:.1f} s).")
    nucleos = sorted({n for d in clu.values() for n in d["nucleos"]})
    if nucleos:
        md.append(f"- Núcleos del clúster real: {nucleos[-1]}.")
    md.append("")

    # Velocidad por núcleo
    mk, mc = ms_por_megapixel(RES_KIND), ms_por_megapixel(RES)
    if mk.size and mc.size:
        md += ["## Velocidad de un núcleo (milisegundos por megapíxel, lectura incluida)", "",
               "| Entorno | mediana [ms/MP] | p90 [ms/MP] | fotos medidas |", "|---|---|---|---|",
               f"| kind | {np.median(mk):.1f} | {np.percentile(mk, 90):.1f} | {mk.size} |",
               f"| clúster real | {np.median(mc):.1f} | {np.percentile(mc, 90):.1f} | {mc.size} |", "",
               f"Un núcleo del clúster tarda **{np.median(mc) / np.median(mk):.2f}×** lo que uno de la laptop "
               "por megapíxel.", ""]

    # Sobrecosto
    for e in ENTORNOS:
        v = [f["sobrecosto"] for f in filas if f["entorno"] == e]
        lst = [f["list"] for f in filas if f["entorno"] == e]
        if v:
            md.append(f"- Sobrecosto promedio T − Σtᵢ/p en {ENTORNOS[e]}: {np.mean(v):.1f} s; "
                      f"listar la carpeta: {np.mean(lst) * 1000:.0f} ms por pod.")
    md.append("")

    # Arranque
    ruta_arr = os.path.join(RES, "arranque.csv")
    if os.path.exists(ruta_arr):
        filas_a, prom, nodos = grafica_arranque(ruta_arr)
        fria = [float(f["arranque_s"]) for f in filas_a if f["tipo"] == "fria"]
        cal = [float(f["arranque_s"]) for f in filas_a if f["tipo"] == "caliente"]
        desc = [float(f["descarga_s"]) for f in filas_a if f["tipo"] == "fria"]
        tam = next((f["tamano_imagen_mb"] for f in filas_a if f["tamano_imagen_mb"]), "?")
        md += ["## Arranque con y sin la imagen", "",
               "| Nodo | sin imagen [s] | con imagen [s] |", "|---|---|---|"]
        md += [f"| {n} | {prom[(n, 'fria')]:.1f} | {prom[(n, 'caliente')]:.1f} |" for n in nodos]
        md += ["", f"Promedio: **{np.mean(fria):.1f} s sin imagen** vs. **{np.mean(cal):.1f} s con imagen**; "
               f"la descarga desde GHCR ({tam} MB) se lleva {np.mean(desc):.1f} s. "
               "En el barrido la imagen ya estaba en todos los nodos (precalentada), así que T(p) no incluye "
               "descargas; en la demostración (primera corrida) sí.", "",
               "![arranque](grafica_arranque.png)", ""]

    # Cuello de botella
    m = resumen_monitoreo()
    if m["nodos"] or m["red"] or m["almacenamiento"]:
        grafica_monitoreo(m)
        md += ["## Cuello de botella", ""]
        if m["red"]:
            md += ["**Red (worker → líder):**", "", "| Nodo | ancho de banda [Gbit/s] | latencia [ms] |",
                   "|---|---|---|"] + [f"| {r['nodo']} | {r['ancho_banda_gbps']} | {r['latencia_ms']} |"
                                       for r in m["red"]] + [""]
        if m["almacenamiento"]:
            md += ["**Lectura de las fotos (sin caché):**", "", "| Medición | segundos | MB/s |", "|---|---|---|"]
            md += [f"| {r['medicion']} | {r['segundos']} | {r['mb_por_segundo']} |" for r in m["almacenamiento"]]
            md.append("")
        if m["nodos"] and m["job"]:
            job = m["job"]
            md += [f"**Job monitoreado:** {job['job']} (p = {job['parallelism']}, T = {job['T_segundos']} s). "
                   "Promedios solo de los intervalos con el nodo trabajando:", "",
                   "| Nodo | CPU ocupada [%] | iowait [%] | steal [%] |", "|---|---|---|---|"]
            md += [f"| {n} | {d['cpu']:.0f} | {d['iowait']:.1f} | {d['steal']:.1f} |" for n, d in m["nodos"].items()]
            md.append("")
            if m.get("disco_lider"):
                dl = m["disco_lider"]
                md.append(f"Disco del líder ({dl['device']}): %util máximo {dl['util_max']:.0f} %, promedio "
                          f"{dl['util_prom']:.0f} %, lectura máxima {dl['lectura_max_mb_s']:.1f} MB/s.")
            js = m.get("job_summary")
            if js:
                mb = sum(i["bytes_asignados"] for i in js["por_indice"]) / 1e6
                md.append(f"El Job leyó {mb:.0f} MB por NFS en {job['T_segundos']} s → "
                          f"{mb / job['T_segundos']:.1f} MB/s en promedio.")
            md += ["", "![monitoreo](grafica_monitoreo.png)", ""]

            # Veredicto automático (revísalo y explícalo con tus palabras en el reporte)
            cpu = np.mean([d["cpu"] for d in m["nodos"].values()])
            iow = np.mean([d["iowait"] for d in m["nodos"].values()])
            steal = np.mean([d["steal"] for d in m["nodos"].values()])
            util = m.get("disco_lider", {}).get("util_max", 0)
            pistas = []
            if cpu >= 80 and iow < 10:
                pistas.append(f"CPU: los nodos estuvieron en {cpu:.0f} % de CPU con {iow:.1f} % de iowait → "
                              "el límite es la CPU de los workers.")
            if iow >= 10 or util >= 80:
                pistas.append(f"Almacenamiento: iowait {iow:.1f} % y disco del líder hasta {util:.0f} % → "
                              "la lectura por NFS / el disco del líder pesa.")
            if steal >= 5:
                pistas.append(f"Steal {steal:.1f} %: el hipervisor de {NUBE} le está quitando CPU a las VMs burstable "
                              "(créditos de CPU agotados o vecinos ruidosos).")
            if not pistas:
                pistas.append(f"Ningún recurso saturado (CPU {cpu:.0f} %, iowait {iow:.1f} %, disco {util:.0f} %): "
                              "el tiempo se va en sobrecosto de orquestación (arranque de pods, red).")
            md += ["**Lectura automática de los datos:**", ""] + [f"- {p}" for p in pistas] + [""]

    # Costo
    ruta_costo = os.path.join(EXAMEN, "evidencias", "99-costo.md")
    if os.path.exists(ruta_costo):
        with open(ruta_costo, encoding="utf-8") as f:
            md += ["## Costo (Ruta B)", "", f.read().replace("# ", "### ", 1)]

    with open(os.path.join(RES, "analisis.md"), "w", encoding="utf-8") as f:
        f.write("\n".join(md) + "\n")
    with open(os.path.join(RES, "tabla_kind_vs_cluster.md"), "w", encoding="utf-8") as f:
        f.write("\n".join(tabla_md(filas)) + "\n")
    print("\n".join(tabla_md(filas)))
    print(f"\nListo: {os.path.relpath(RES, RAIZ)}/analisis.md y gráficas")


if __name__ == "__main__":
    main()
