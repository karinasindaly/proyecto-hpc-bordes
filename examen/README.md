# Examen HPC — Detección de bordes en un clúster real (Ruta B: AWS)

Es el mismo proyecto de detección de bordes, con el mismo dataset (**DIV2K validación, 100 fotos 2K**).
La diferencia es que ahora corre en un **clúster k3s de 3 instancias EC2 en AWS** y no en kind
dentro de una laptop. El código de `app/` no cambia. Lo que cambia es la infraestructura: hay red real
entre nodos, la imagen está en un registro público (GHCR) y el almacenamiento se comparte por NFS.

**Pregunta central:** ¿qué cambia en el rendimiento cuando los pods corren de verdad en máquinas
distintas? La línea base es `resultados/tiempos.csv`, el barrido del proyecto en kind.

**Autora:** Karina Sindaly Pérez Lumbreras · **Ruta elegida:** B (nube, AWS — plan gratuito)

> Los scripts de `scripts/azure/` son una alternativa equivalente para Azure for Students. La nube activa se elige
> con `NUBE=` en `config.env`.

## Máquinas

| Rol | Nombre (= hostname = nodo) | Tipo EC2 | vCPU | RAM | Sistema | IP privada |
|---|---|---|---|---|---|---|
| Líder: control-plane de k3s, servidor NFS y también nodo de trabajo | `hpc-lider` | c7i-flex.large | 2 | 4 GiB | Ubuntu 24.04 LTS | 10.0.1.10 |
| Worker (agente k3s + cliente NFS) | `hpc-worker1` | c7i-flex.large | 2 | 4 GiB | Ubuntu 24.04 LTS | 10.0.1.11 |
| Worker (agente k3s + cliente NFS) | `hpc-worker2` | c7i-flex.large | 2 | 4 GiB | Ubuntu 24.04 LTS | 10.0.1.12 |
| **Total** | | | **6** | 12 GiB | | |

Región `us-east-1`, zona `us-east-1a`. CPU: Intel Xeon Platinum 8488C (Sapphire Rapids); kernel 7.0.0-1018-aws;
k3s v1.37. Detalle en `evidencias/02-nodos.txt`. La laptop de kind (línea base): Windows, 12 núcleos lógicos y 7.4 GB asignados a Docker Desktop.
El líder también corre pods (k3s lo permite por defecto), así que trabajan los 6 núcleos.

> **¿Por qué c7i-flex.large?** Es de los tipos que permite el plan gratuito de AWS, tiene 2 vCPU y 4 GiB y no es
> *burstable* (no se frena por créditos de CPU). `06-cuello-botella.sh` midió `%steal` ≈ 0 %.

## Diagrama de la red

```mermaid
flowchart LR
  laptop["Laptop (Windows + Git Bash)<br/>az CLI · ssh"]
  ghcr[("GHCR<br/>ghcr.io/karinasindaly/bordes:1.0<br/>amd64 + arm64")]
  div2k[("DIV2K<br/>data.vision.ee.ethz.ch")]
  subgraph azure["AWS us-east-1 · VPC vpc-hpc-bordes 10.0.0.0/16"]
    subgraph subnet["Subred pública 10.0.1.0/24 · grupo de seguridad sg-hpc-bordes"]
      lider["hpc-lider 10.0.1.10<br/>k3s server :6443<br/>NFS /srv/datos :2049<br/>kubelet :10250"]
      w1["hpc-worker1 10.0.1.11<br/>k3s agent · kubelet :10250<br/>cliente NFS"]
      w2["hpc-worker2 10.0.1.12<br/>k3s agent · kubelet :10250<br/>cliente NFS"]
    end
  end
  laptop -- "SSH 22 (solo tu IP)" --> lider
  laptop -- "SSH 22" --> w1 & w2
  w1 & w2 -- "6443/TCP API" --> lider
  lider -- "10250/TCP kubelet" --> w1 & w2
  lider <-. "8472/UDP VXLAN flannel" .-> w1 & w2
  w1 & w2 -- "2049/TCP NFS" --> lider
  ghcr -- "pull de la imagen" --> lider & w1 & w2
  div2k -- "descarga directa al NFS" --> lider
```

Reglas del grupo de seguridad (`scripts/aws/01-crear-infra.sh`):

| Puerto | Protocolo | Origen | Para qué |
|---|---|---|---|
| 22 | TCP | IP pública de la laptop y la subred | SSH |
| 6443 | TCP | 10.0.1.0/24 | API de Kubernetes (los workers se unen al líder) |
| 10250 | TCP | 10.0.1.0/24 | kubelet (logs, exec, métricas) |
| 8472 | UDP | 10.0.1.0/24 | VXLAN de flannel (red de pods entre nodos) |
| 2049 | TCP | 10.0.1.0/24 | NFS |
| 5201 | TCP | 10.0.1.0/24 | iperf3 (medición de red) |
| ICMP | — | 10.0.1.0/24 | ping (latencia) |

## Qué cambia respecto a kind

| | kind (proyecto) | Clúster real (examen) |
|---|---|---|
| Nodos | 1 control-plane + 3 workers como contenedores en una laptop | 3 instancias EC2: el líder también es worker |
| Red entre nodos | bridge de Docker dentro de la laptop | subred de la VPC + VXLAN de flannel |
| Imagen | `kind load docker-image` (`imagePullPolicy: Never`) | `ghcr.io/karinasindaly/bordes:1.0` pública y multi-plataforma (`IfNotPresent`) |
| Datos | `hostPath` → carpeta `datos/` de la laptop | PV NFS `ReadWriteMany` + PVC → `/srv/datos` del líder |
| Reparto | `topologySpreadConstraints` | igual, y además `tolerations` de 30 s para recrear índices si un nodo se apaga |
| Recursos por pod | 500m / 1 CPU, 512 Mi / 1 Gi | iguales, para que la comparación sea justa |

## Estructura

```
examen/
  config.env                 región, tamaños, nombres, IPs e imagen (todo se cambia aquí)
  k8s/
    pv-pvc.yaml              PersistentVolume NFS (ReadWriteMany, Retain) + PersistentVolumeClaim
    job-cluster.yaml         Job indexado: imagen de GHCR, PVC, topologySpread, tolerations
    job-arranque.yaml        Job de 1 pod fijado a un nodo (medir el arranque con/sin imagen)
  scripts/
    aws/                     ← EN TU LAPTOP (Git Bash con AWS CLI) — nube usada
      comun-aws.sh             funciones: credenciales, ids de instancias, IPs, ssh/scp
      01-crear-infra.sh        VPC, subred, internet gateway, grupo de seguridad, 3 instancias
      02-instalar-cluster.sh   NFS + k3s en el líder, agentes en los workers, evidencias de la Parte 1
      traer-resultados.sh      copia resultados/ y evidencias/ del líder a tu repo local
      99-borrar-todo.sh        costo aproximado + borra TODO + evidencia del borrado
      costo_aws.py             costo con los precios de lista de us-east-1
    azure/                   ← alternativa equivalente para Azure for Students
      00-verificar-cuota.sh    regiones permitidas, cuota de vCPU y tamaños disponibles
      01-crear-infra.sh        grupo de recursos, VNet, NSG con puertos, 3 VMs
      02-instalar-cluster.sh   NFS + k3s en el líder, agentes en los workers, evidencias de la Parte 1
      traer-resultados.sh      copia resultados/ y evidencias/ del líder a tu repo local
      99-borrar-todo.sh        costo aproximado + borra TODO + evidencia del borrado
      costo.py                 costo con la API pública de precios de Azure
    nodos/                   ← los copia y ejecuta 02-instalar-cluster.sh en cada VM
      instalar-lider.sh        servidor NFS, k3s server, Python, repositorio
      instalar-worker.sh       cliente NFS, k3s agent
      probar-montaje-nfs.sh    montaje NFS manual desde un worker
    cluster/                 ← EN LA VM LÍDER (donde está kubectl)
      comun.sh                 funciones compartidas
      01-descargar-datos-nfs.sh  DIV2K directo al NFS
      02-imagen-y-pvc.sh       verifica que la imagen sea pública y multi-plataforma; PV/PVC Bound
      03-demo.sh               8 tareas, 4 en paralelo, con mosaico y pods en 3 nodos
      04-barrido.sh            block y lpt × p = 1, 2, 4, 8 (+núcleos) × 3 repeticiones
      05-arranque-imagen.sh    arranque del pod con y sin la imagen, por nodo
      06-cuello-botella.sh     iperf3, lectura local vs. NFS, mpstat/iostat durante un Job
      07-prueba-fallo.sh       drenar o apagar un worker a mitad del Job (defensa)
      08-lanzar-job.sh         Job con el parallelism que pida el docente (defensa)
    publicar-imagen.sh       alternativa local a GitHub Actions para publicar en GHCR
    analyze_cluster.py       Parte 4: tablas, gráficas y analisis.md
  resultados/                tiempos-cluster.csv, arranque.csv, monitoreo/, gráficas, analisis.md
  evidencias/                salidas de terminal de cada evidencia pedida
  docs/reporte-examen.md     plantilla del reporte (máx. 4 páginas)
.github/workflows/imagen-ghcr.yml   construye y publica la imagen amd64 + arm64
```

## Pasos para reproducirlo

### 0. Requisitos en la laptop (Windows)

- Git para Windows (trae Git Bash, `ssh` y `scp`) y Python 3.
- AWS CLI: `python -m pip install --user awscli` (o el instalador oficial de AWS CLI v2).
- Cuenta de AWS en el **plan gratuito** (100 USD de crédito; no cobra) con una clave de acceso en
  `~/.aws/credentials`, o AWS Academy Learner Lab pegando el bloque `[default]` de *AWS Details* en
  `examen/credenciales-aws.txt` (está en `.gitignore`).

### 1. Imagen pública en GHCR (Parte 2)

1. Haz push del repositorio. El workflow **Imagen bordes en GHCR** corre solo; también puedes lanzarlo a
   mano en la pestaña **Actions → Run workflow**. Construye `linux/amd64` y `linux/arm64`.
2. Hazla pública una sola vez: GitHub → tu perfil → **Packages → bordes → Package settings → Change
   visibility → Public**.
3. Sin Actions: `GHCR_TOKEN=<token con write:packages> examen/scripts/publicar-imagen.sh`.

### 2. Montar el clúster (Parte 1)

```bash
examen/scripts/aws/01-crear-infra.sh           # ~3 min
examen/scripts/aws/02-instalar-cluster.sh      # ~5 min → evidencias/02-nodos.txt y 03-montaje-nfs-manual.txt
```

### 3. En el líder: datos, PV/PVC, demo y experimentos (Partes 1–3)

```bash
ssh -i ~/.ssh/hpc_bordes ubuntu@<IP_PUBLICA_LIDER>
cd ~/proyecto-hpc-bordes/examen

scripts/cluster/01-descargar-datos-nfs.sh   # DIV2K → /srv/datos/entrada
scripts/cluster/02-imagen-y-pvc.sh          # imagen pública multi-arch + PVC Bound
scripts/cluster/03-demo.sh                  # pods en 3 nodos + resultados/mosaico_cluster.png
scripts/cluster/04-barrido.sh               # ~1–1.5 h → resultados/tiempos-cluster.csv
scripts/cluster/05-arranque-imagen.sh       # → resultados/arranque.csv
scripts/cluster/06-cuello-botella.sh        # → resultados/monitoreo/
python3 scripts/analyze_cluster.py          # → resultados/analisis.md y gráficas
```

Si el barrido se corta (por ejemplo, porque se cerró el SSH), vuelve a correrlo y se salta lo que ya
está. Para que no dependa de la conexión: `nohup scripts/cluster/04-barrido.sh > barrido.log 2>&1 &`.

### 4. Traer los resultados y borrar todo (Ruta B)

```bash
# en la laptop
examen/scripts/aws/traer-resultados.sh
examen/scripts/aws/99-borrar-todo.sh         # pide escribir hpc-bordes para confirmar
git add examen && git commit -m "Examen: resultados del clúster real" && git push
```

> Mientras no estés midiendo, detén las instancias (EC2 → Instancias → Detener) para no gastar crédito.
> Al iniciarlas de nuevo las IPs privadas no cambian y k3s y el NFS arrancan solos; las IPs públicas
> sí cambian, pero los scripts las consultan cada vez.

## Defensa en vivo (15 min)

```bash
kubectl get nodes -o wide                                  # clúster encendido
scripts/cluster/08-lanzar-job.sh 6                         # parallelism que pida el docente
scripts/cluster/07-prueba-fallo.sh hpc-worker1             # drena un worker a mitad del Job
kubectl uncordon hpc-worker1
scripts/cluster/07-prueba-fallo.sh hpc-worker2 apagar      # o lo apaga (sudo poweroff)
```

**Lo que se midió en el ensayo** (`evidencias/09-*.txt`):
- *Drain* de `hpc-worker2` con 3 tareas: el pod del índice 1 recibió la orden de terminar, pero en AWS cada pod
  tarda ~6 s y alcanzó a terminar dentro de su periodo de gracia, así que el índice quedó completo en ese nodo;
  el Job terminó 3/3, 100 fotos, 0 errores.
- *Apagado* de `hpc-worker2`: el nodo pasó a `NotReady` en ~50 s, su pod (índice 1) quedó en `Terminating`;
  con el taint `out-of-service` el Job **recreó el índice 1 en `hpc-worker1`** y terminó 3/3 en 73 s, 0 errores.

**¿Qué pasa con los índices que corrían en el nodo drenado?** `kubectl drain` marca el nodo como no
programable (cordon) y **desaloja** sus pods: les manda SIGTERM y les da `terminationGracePeriodSeconds` (5 s en
este Job) para terminar. Si el pod alcanza a terminar, su índice cuenta como completado; si no, se mata. Para el Job, esos índices no terminaron, así que su
controlador crea un pod nuevo **con el mismo índice** en otro nodo. Cada desalojo cuenta como un fallo
de ese índice, y `backoffLimitPerIndex: 2` deja reintentar dos veces. Los índices que ya habían
terminado no se repiten, porque su `part-XXXX.csv/json` ya está en el NFS. Como todos los nodos leen y
escriben en el mismo volumen `ReadWriteMany`, el pod nuevo encuentra las mismas fotos y escribe en la
misma carpeta, y `merge.py` junta las 16 partes igual que siempre.

**Si se apaga la VM:** el nodo deja de reportarse y a los ~40 s pasa a `NotReady`. Por las tolerations
de 30 s del Job, sus pods se marcan para borrar, pero quedan en `Terminating` porque el kubelet ya no
responde. Con el taint `node.kubernetes.io/out-of-service` (apagado no ordenado) Kubernetes los da por
muertos, y el Job recrea esos índices en los nodos vivos. Lo que se pierde es el trabajo a medias de
esos pods; el resto ya está guardado en el NFS.

## Evidencias (rúbrica)

| Rúbrica | Archivo |
|---|---|
| Clúster multinodo: 3 nodos Ready en máquinas distintas | `evidencias/01-vms-aws.txt`, `evidencias/02-nodos.txt` |
| NFS montado a mano desde un worker | `evidencias/03-montaje-nfs-manual.txt` |
| Imagen pública multi-plataforma en GHCR | `evidencias/04-imagen-ghcr.txt` |
| Dataset descargado directo en el NFS | `evidencias/05-dataset-nfs.txt` |
| PV/PVC NFS ReadWriteMany en estado Bound | `evidencias/06-pv-pvc.txt` |
| Demo: pods en 3 nodos + mosaico | `evidencias/07-demo-pods-nodos.txt`, `resultados/mosaico_cluster.png` |
| Barrido completo | `resultados/tiempos-cluster.csv` |
| Arranque con y sin imagen | `resultados/arranque.csv`, `evidencias/08-arranque-imagen.txt` |
| Gráfica kind vs. clúster | `resultados/grafica_kind_vs_cluster.png`, `resultados/tabla_kind_vs_cluster.md` |
| Cuello de botella con datos | `resultados/monitoreo/`, `resultados/grafica_monitoreo.png`, `resultados/analisis.md` |
| Prueba de fallo | `evidencias/09-prueba-fallo-drain.txt`, `evidencias/09-prueba-fallo-apagar.txt` |
| Costo y limpieza (Ruta B) | `evidencias/99-costo.md`, `evidencias/99-recursos-borrados.txt` |
| Reporte | `docs/reporte-examen.md` |

> Nota sobre la demostración: el enunciado pide 400 fotos, pero DIV2K, el dataset del proyecto, tiene
> 100. Se usan las 100 para mantener el mismo dataset que en kind.
