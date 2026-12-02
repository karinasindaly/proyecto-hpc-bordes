# Detección de bordes por lotes con Jobs indexados en Kubernetes — DIV2K

Proyecto de Cómputo de Alto Rendimiento. Un Job indexado de Kubernetes reparte las **100 fotos 2K del
dataset DIV2K (validación)** entre 16 tareas. Cada pod aplica escala de grises → desenfoque gaussiano →
Sobel → umbral. Después se mide el speedup al aumentar el paralelismo y se comparan tres estrategias de
reparto: bloques, cíclica y por tamaño (LPT).

**Autora:** Karina Sindaly Pérez Lumbreras

DIV2K es el caso extremo del proyecto: son pocas fotos y muy grandes. Con 100 fotos y 16 tareas, a cada
índice le tocan 6 o 7 fotos, así que una sola foto pesada desbalancea mucho la carga.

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
