# Detección de bordes por lotes con Jobs indexados en Kubernetes — DIV2K

Proyecto de Cómputo de Alto Rendimiento. Un Job indexado de Kubernetes reparte las **100 fotos 2K del
dataset DIV2K (validación)** entre 16 tareas. Cada pod aplica escala de grises → desenfoque gaussiano →
Sobel → umbral. Después se mide el speedup al aumentar el paralelismo y se comparan tres estrategias de
reparto: bloques, cíclica y por tamaño (LPT).

**Autora:** Karina Sindaly Pérez Lumbreras

DIV2K es el caso extremo del proyecto: son pocas fotos y muy grandes. Con 100 fotos y 16 tareas, a cada
índice le tocan 6 o 7 fotos, así que una sola foto pesada desbalancea mucho la carga.

## EP.02.03 — Proyecto de programación paralela (secuencial vs. 2 modelos paralelos)

Este repositorio también es mi evidencia del **EP.02.03**: el mismo problema (detección de bordes en las
100 fotos 2K de DIV2K) se resolvió con una **versión secuencial** y **dos modelos de paralelismo distintos**.

| Carpeta | Versión | Modelo |
|---|---|---|
| [`secuencial/`](secuencial/bordes_secuencial.py) | Secuencial base (referencia) | 1 proceso |
| [`paralelo_multiprocessing/`](paralelo_multiprocessing/bordes_multiprocessing.py) | Paralela 1 | **Memoria compartida**: `multiprocessing.Pool`, reparto dinámico de mayor a menor |
| [`paralelo_kubernetes/`](paralelo_kubernetes/README.md) | Paralela 2 | **Memoria distribuida**: Job indexado de Kubernetes (pods en 3 nodos) |
| [`experimentos/`](experimentos/) | `barrido_local.py` y `analisis_ep0203.py` | 1, 2, 4, 8 procesos × 3 repeticiones |
| [`resultados/ep0203/`](resultados/ep0203/) | Tiempos, verificación, tabla y gráficas | |

Las tres versiones usan exactamente las mismas funciones del pipeline (`app/worker.py`).

### Equipo de cómputo
- **Laptop:** AMD Ryzen 5 8645HS (6 núcleos / 12 hilos) con Windows; la GPU integrada no se usó.
- **Secuencial y multiprocessing:** entorno Linux (máquina virtual) en la laptop con **4 CPU lógicas (2 núcleos × 2 hilos)** y 3.9 GB de RAM, Python 3.10.12, NumPy 2.2.6.
- **Kubernetes:** kind sobre Docker Desktop en la misma laptop (12 núcleos lógicos y 7.4 GB asignados a Docker), 3 workers, cada pod con request de 0.5 CPU y límite de 1 CPU.

### Reproducir
```bash
pip install -r requirements.txt
scripts/descargar-datos.sh div2k                 # 100 fotos en datos/entrada
python3 experimentos/barrido_local.py            # secuencial + multiprocessing p=1,2,4,8 × 3
# (Kubernetes: scripts/crear-cluster.sh y scripts/barrido.sh, ver abajo)
python3 experimentos/analisis_ep0203.py          # tabla y gráficas en resultados/ep0203/
```

### Verificación de correctitud
- **Multiprocessing:** en las 15 corridas el mapa de bordes de **cada foto** tiene la misma huella MD5 que en la versión secuencial (resultado idéntico bit por bit).
- **Kubernetes:** en las 3600 fotos procesadas en el barrido (36 Jobs × 100 fotos), la proporción de bordes coincide con la secuencial (diferencia máxima 0.00000).

### Resultados (media de 3 repeticiones)

| Modelo | p | T(p) [s] | desv. [s] | S(p) | E(p) | f (Amdahl) |
|---|---|---|---|---|---|---|
| Secuencial | 1 | 22.38 | 0.81 | 1.00 | 1.00 | — |
| Multiprocessing | 1 | 19.91 | 0.26 | 1.12 | 1.12 | — |
| Multiprocessing | 2 | 11.07 | 0.31 | 2.02 | 1.01 | ≈ 1 |
| Multiprocessing | 4 | 7.55 | 0.28 | 2.96 | 0.74 | 0.884 |
| Multiprocessing | 8 | 8.97 | 0.73 | 2.50 | 0.31 | 0.685 |
| Kubernetes (cyclic) | 1 | 126.33 | 9.29 | 1.00 | 1.00 | — |
| Kubernetes (cyclic) | 2 | 64.67 | 7.51 | 1.95 | 0.98 | 0.976 |
| Kubernetes (cyclic) | 4 | 34.00 | 4.58 | 3.72 | 0.93 | 0.974 |
| Kubernetes (cyclic) | 8 | 22.00 | 1.00 | 5.74 | 0.72 | 0.944 |

S(p) = T(1)/T(p) (para multiprocessing T(1) es la versión secuencial; para Kubernetes, el Job con 1 pod a la vez),
E(p) = S(p)/p y f se despeja de la Ley de Amdahl S = 1/((1−f) + f/p). Ajuste de f con todos los puntos:
**f ≈ 0.89** en multiprocessing (p ≤ 4) y **f ≈ 0.95** en Kubernetes.

![Gráficas EP.02.03](resultados/ep0203/graficas_ep0203.png)

### Interpretación
- **Multiprocessing escala casi perfecto hasta 2 procesos** (S = 2.02) y llega a **S = 2.96 con 4**. No llega a 4 porque
  el entorno tiene 2 núcleos físicos con 2 hilos cada uno (*hyperthreading*): los procesos 3 y 4 comparten
  núcleo y caché con los dos primeros. Además, el pipeline recorre arreglos grandes de 2K (escala de grises,
  gaussiano y Sobel) y está limitado por el **ancho de banda de memoria**, que comparten todos los procesos.
- **Con 8 procesos empeora** (8.97 s contra 7.55 s): hay más procesos que CPU lógicas y el sistema pierde tiempo
  cambiando entre ellos (sobresuscripción). Además, 8 procesos con imágenes 2K en memoria presionan los 3.9 GB de RAM.
- **Multiprocessing con 1 proceso fue 11 % más rápido que la secuencial.** El trabajo es el mismo (resultados idénticos),
  así que la diferencia viene del entorno de ejecución. Lo más probable es que el proceso hijo, que empieza con la memoria
  limpia y procesa las fotos de mayor a menor tamaño, reutilice mejor los bloques de memoria que reserva NumPy. Por eso los valores de f con p = 2 salen ≈ 1.
- **Kubernetes escala mejor** (S = 5.74 con 8 pods, f ≈ 0.95) porque la parte paralela es mucho más larga: cada pod
  tiene como máximo 1 CPU y lee las fotos de un volumen montado, así que T(1) = 126 s. Así, el costo fijo de crear
  y programar los pods (la parte secuencial) pesa poco. A la vez, por ese mismo costo de crear contenedores y por el
  límite de CPU, Kubernetes es **más lento en tiempo absoluto** que multiprocessing en un solo equipo (22 s contra 7.5 s).
- **Desbalance de carga:** con 100 fotos y tamaños distintos, la última foto pesada retrasa el final. El reparto
  dinámico de mayor a menor (multiprocessing) y la estrategia cíclica/LPT (Kubernetes) lo reducen
  (índice de desbalance I ≈ 1.1–1.3, ver la tabla de la fase 4).
- **Conclusión:** en un solo equipo conviene la memoria compartida (menos sobrecarga). La memoria distribuida
  escala a más nodos, pero paga el costo de contenedores, red y almacenamiento compartido.

### Uso de asistentes de IA
Usé **Claude** (asistente de IA de Anthropic) como apoyo para estructurar el código de las versiones secuencial y
multiprocessing, los scripts de experimentos y análisis, y para redactar este README. Los experimentos se
ejecutaron en mi laptop y los resultados son mediciones reales.

## Examen: clúster real en Azure

El mismo proyecto corriendo en un clúster k3s de 3 VMs en Azure, con la imagen en GHCR y los datos en
NFS, está en [`examen/`](examen/README.md).

## Estructura

```
app/
  worker.py        procesa las fotos de un índice (block | cyclic | lpt)
  merge.py         une las partes: resultados.csv, summary.json (desbalance I) y mosaico.png
  Dockerfile       imagen bordes:1.0
k8s/
  kind-config.yaml clúster kind: 1 control-plane + 3 workers, datos/ montada en /data
  job-template.yaml Job indexado (completionMode: Indexed, parallelism, requests/limits, hostPath)
scripts/
  descargar-datos.sh  descarga DIV2K en datos/entrada/ y escribe datos/dataset.env
  prueba-local.sh     fase 1: simula 4 índices en la terminal, sin Kubernetes
  crear-cluster.sh    crea el clúster, construye la imagen y la carga en kind
  fase2.sh            primer Job: 8 tareas, 4 en paralelo, con mosaico y evidencia de nodos
  barrido.sh          fase 3: las 36 ejecuciones → resultados/tiempos.csv
  prueba-fallo.sh     fase 3: el índice 3 falla en su primer intento (backoffLimitPerIndex)
  analyze.py          fase 4: tabla T(p), S(p), E(p), f, I + gráficas
  demo.sh             demostración en vivo
  borrar-cluster.sh   elimina el clúster
resultados/          tiempos.csv, tablas, gráficas, mosaicos y evidencias
docs/                plantilla del reporte técnico
```

## Requisitos

| Componente | Versión |
|---|---|
| Docker Desktop (con integración WSL) o Docker Engine | ≥ 24 |
| kind | ≥ 0.29 (necesario para nodos Kubernetes 1.33) |
| kubectl | ≥ 1.33 |
| Python 3 con numpy, pillow, matplotlib | ≥ 3.10 |
| envsubst (gettext-base), curl, unzip | — |
| Equipo | 4 núcleos, 8 GB RAM; asignar a Docker ≥ 4 CPU y 6 GB |

### Instalación en Windows (WSL 2 + Ubuntu)

1. En PowerShell como administrador: `wsl --install -d Ubuntu` y reinicia.
2. Instala Docker Desktop y activa **Settings → Resources → WSL integration → Ubuntu**.
3. Dentro de Ubuntu:

```bash
sudo apt update
sudo apt install -y gettext-base unzip curl python3-numpy python3-pil python3-matplotlib

# kind
curl -Lo kind https://kind.sigs.k8s.io/dl/v0.29.0/kind-linux-amd64
chmod +x kind && sudo mv kind /usr/local/bin/

# kubectl
curl -LO "https://dl.k8s.io/release/$(curl -Ls https://dl.k8s.io/release/stable.txt)/bin/linux/amd64/kubectl"
sudo install kubectl /usr/local/bin/kubectl && rm kubectl
```

> Clona el repositorio **dentro de WSL** (por ejemplo en `~/`), no en `/mnt/c/...`: el disco de
> Windows es mucho más lento y da problemas con los montajes de kind.

## Reproducir todo desde cero

```bash
git clone https://github.com/<usuario>/<repo>.git && cd <repo>

# Fase 1 — datos y versión secuencial
scripts/descargar-datos.sh div2k        # ~430 MB, 100 PNG
scripts/prueba-local.sh block 4         # simula 4 índices → datos/salida/local-block/mosaico.png

# Fase 2 — clúster y primer Job indexado
scripts/crear-cluster.sh                # kind + docker build + kind load
scripts/fase2.sh                        # 8 tareas, 4 en paralelo → resultados/fase2_pods.txt y mosaico

# Fase 3 — experimentos
scripts/barrido.sh                      # 36 ejecuciones → resultados/tiempos.csv
scripts/prueba-fallo.sh                 # → resultados/prueba_fallo.txt

# Fase 4 — análisis
python3 scripts/analyze.py              # tablas y gráficas en resultados/

# Demostración en vivo
scripts/demo.sh
```

Si el barrido se interrumpe, vuelve a correr `scripts/barrido.sh`: se salta las ejecuciones que ya están
en `tiempos.csv`.

## Cómo funciona

- **Datos compartidos:** `datos/` del repositorio se monta en `/data` de los 3 workers (`extraMounts`
  de kind) y en cada pod con un volumen `hostPath`. Las fotos están en `/data/entrada`, los resultados
  se escriben en `/data/salida/<job>`.
- **Job indexado:** `completionMode: Indexed` con `completions: 16`. Kubernetes crea los pods 0–15 y
  nunca corre más de `parallelism` a la vez. Cada pod lee su índice de `JOB_COMPLETION_INDEX`.
- **Recursos:** cada pod pide 500m de CPU y 512 Mi (requests) con tope de 1 CPU y 1 Gi (limits).
  Se pueden cambiar con `CPU_REQUEST=... CPU_LIMIT=... scripts/barrido.sh`.
- **Reparto en nodos:** `topologySpreadConstraints` reparte los pods entre los 3 workers.
- **Estrategias:**
  - `block`: bloques contiguos de la lista ordenada por nombre.
  - `cyclic`: la foto *i* va a la tarea *i mod 16*.
  - `lpt`: fotos de mayor a menor tamaño de archivo; cada una va a la tarea con menos bytes acumulados.
- **Tiempo de pared:** `T(p) = .status.completionTime − .status.startTime` del Job.
- **Desbalance:** `I = max(t_i) / promedio(t_i)` con el `compute_seconds` que cada pod escribe en su
  `part-XXXX.json`.
- **Tolerancia a fallos:** con `FAIL_INDEX=3` el índice 3 sale con código 1 en su primer intento.
  `backoffLimitPerIndex: 2` hace que Kubernetes reintente solo ese índice.
- **Archivos dañados:** se registran como error en el CSV y el pod sigue con la siguiente foto.

## Resultados generados

| Archivo | Contenido |
|---|---|
| `resultados/tiempos.csv` | 36 filas: estrategia, p, repetición, T, I, tiempos por pod, pods por nodo |
| `resultados/tabla_rendimiento.md` | T(p), S(p), E(p), f e I promedio por estrategia |
| `resultados/grafica_speedup.png` | speedup vs p con la línea ideal |
| `resultados/grafica_eficiencia.png` | eficiencia vs p |
| `resultados/grafica_desbalance.png` | desbalance I por estrategia |
| `resultados/costo_por_foto.png`, `correlaciones.md` | tamaño de archivo y megapíxeles vs milisegundos |
| `resultados/fase2_pods.txt`, `mosaico_fase2.png` | evidencia de la fase 2 |
| `resultados/prueba_fallo.txt` | `kubectl describe job` con el reintento del índice 3 |
| `resultados/mosaico_demo.png` | mosaico de la demostración |
