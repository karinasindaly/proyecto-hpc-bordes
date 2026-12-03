# Reporte del examen: detección de bordes en un clúster real

**Cómputo de Alto Rendimiento** · Docente: José Javier Moya Moya
**Alumna:** Karina Sindaly Pérez Lumbreras · Matrícula 125055536 · IDIA 211 · Universidad Politécnica de Querétaro
**Ruta:** B (nube: AWS, plan gratuito) · **Dataset:** DIV2K validación, 100 fotos 2K (449 MB) · 3 de diciembre de 2026

> Versión en Word/PDF con membrete: `Reporte_Examen_HPC_Karina_Perez.docx` / `.pdf` en esta carpeta.

## 1. Infraestructura

| | kind (proyecto, línea base) | Clúster real (examen) |
|---|---|---|
| Nodos | 1 control-plane + 3 workers como contenedores en 1 laptop | 3 instancias EC2 `c7i-flex.large` en `us-east-1a` |
| CPU / RAM | Laptop Windows: 12 núcleos lógicos, 7.4 GB para Docker | 3 × (2 vCPU Xeon Platinum 8488C, 4 GiB) = **6 vCPU** |
| Red | bridge de Docker | VPC 10.0.0.0/16, subred 10.0.1.0/24, VXLAN de flannel (8472/UDP) |
| Imagen | `kind load` | `ghcr.io/karinasindaly/bordes:1.0` pública, amd64 + arm64 (68 MB) |
| Datos | `hostPath` (disco de la laptop) | NFS del líder (`/srv/datos`) como PV/PVC **ReadWriteMany** |

`hpc-lider` (10.0.1.10) es control-plane de k3s v1.37, servidor NFS y también corre pods; `hpc-worker1`
(10.0.1.11) y `hpc-worker2` (10.0.1.12) son agentes. El grupo de seguridad solo abre, dentro de la subred,
6443/TCP (API), 10250/TCP (kubelet), 8472/UDP (flannel), 2049/TCP (NFS), 5201/TCP (iperf3) e ICMP; SSH solo
desde las IPs de la laptop. El Job es el mismo del proyecto (16 tareas, 500m/1 CPU por pod) con la imagen de
GHCR, el PVC y `topologySpreadConstraints`: en la demostración (8 tareas, p = 4) los pods se repartieron 4/2/2
entre los 3 nodos y el mosaico salió correcto (100 fotos, 0 errores). Diagrama y pasos: `examen/README.md`.

## 2. T(p), S(p) y E(p): kind vs. clúster real

Promedio de 3 repeticiones; S y E de cada entorno contra su propio T(1).

| p | kind block T [s] | kind S | kind E | AWS block T [s] | AWS S | AWS E | AWS lpt T [s] | AWS lpt E |
|---|---|---|---|---|---|---|---|---|
| 1 | 131.0 | 1.00 | 1.00 | 77.0 | 1.00 | 1.00 | 76.0 | 1.00 |
| 2 | 68.7 | 1.91 | 0.95 | 35.3 | 2.18 | 1.09 | 35.7 | 1.07 |
| 4 | 35.7 | 3.67 | 0.92 | 19.3 | 3.98 | 1.00 | 20.0 | 0.95 |
| 6 | — | — | — | 15.0 | 5.13 | 0.86 | 15.7 | 0.81 |
| 8 | 22.3 | 5.87 | 0.73 | 13.0 | 5.92 | 0.74 | 13.3 | 0.71 |

![T(p), S(p) y E(p) de kind y del clúster real](../resultados/grafica_kind_vs_cluster.png)

## 3. ¿Escala mejor o peor el clúster real?

**Escala igual o mejor y es más rápido en todos los puntos:** T(4) baja de 35.7 s a 19.3 s y E(4) sube de 0.92 a
1.00. Con p = 8 ambos quedan en E ≈ 0.73. Explicación con datos:

- **Núcleos totales:** el clúster tiene 6 vCPU, menos que los 12 núcleos lógicos de la laptop. Hasta p = 4 cada
  pod tiene su vCPU; con p = 6 se usan todas (E = 0.86) y con p = 8 hay más pods que vCPU y algunos esperan
  (E = 0.74). En kind la caída a p = 8 no es por núcleos sino por compartir memoria y CPU de una sola laptop.
- **Núcleos más rápidos:** un núcleo de AWS procesa una foto en **69 ms/MP** (mediana) contra **237 ms/MP** en la
  laptop, 3.4× más rápido. Por eso el cómputo total de las 16 tareas baja de ~60 s a ~18 s.
- **El sobrecosto de Kubernetes domina con p bajo:** con p = 1 los 16 pods corren uno tras otro y cada uno paga
  ~3.7 s de programar, crear el contenedor y montar el NFS. De los 77 s de T(1), **59 s son sobrecosto** y solo
  18 s son cómputo. Con p = 2 ese sobrecosto se reparte entre dos filas de pods y por eso S(2) = 2.18 > 2
  (eficiencia "superlineal" aparente: se paraleliza también el arranque, no solo el cómputo).
- **Latencia de red:** iperf3 da 9.5 y 5.0 Gbit/s entre worker y líder, con ping de 0.3 ms. El Job solo necesita
  28 MB/s (450 MB en 16 s), menos del 5 % del enlace: la red no limita.
- **Lectura por NFS en vez de disco local:** leer las 100 fotos sin caché tarda 2.5 s en el disco del líder
  (179 MB/s) y 2.8 s por NFS desde un worker (160 MB/s); con las fotos ya en la RAM del líder, 0.39 s (1.16 GB/s).
  El NFS añade ~0.3 s por pasada completa, despreciable frente a T. Listar la carpeta por NFS tarda 3 ms por pod.
- **Descarga de la imagen:** un pod arranca en 0.9 s sin la imagen y 0.3 s con ella; la descarga de los 68 MB
  desde GHCR dentro de AWS tarda solo 0.4 s. Solo se paga una vez por nodo; el barrido usó la imagen
  precalentada. (En una red doméstica esta diferencia sería mucho mayor.)

## 4. Throughput y cuello de botella

- El clúster procesa como máximo **7.7 fotos/s** (block, p = 8, T = 13.0 s), contra 4.5 fotos/s en kind.
- Job monitoreado con p = 6 (T = 16 s): CPU ocupada **57–64 %** en los tres nodos, iowait 1–12 % (el más alto en
  el líder, que sirve el NFS), steal ≈ 0 %. El disco del líder llegó a 76 % de uso en picos, con 17 % en promedio.
- **Conclusión:** ni la red ni el NFS saturan y la CPU no llega al 100 %. El cuello de botella es el
  **sobrecosto de orquestación por pod** (crear el pod, arrancar el contenedor, montar el volumen: ~3–4 s
  por pod frente a 1–3 s de cómputo por tarea), seguido por la **CPU** cuando p supera los 6 núcleos. El único
  recurso compartido que se acerca a su límite es el **disco del líder** en los picos de lectura.
- Para mejorarlo: menos tareas más grandes (menos pods que arrancar), o nodos con más núcleos; para crecer a
  muchos más nodos, repartir los datos (o un almacenamiento distribuido) para no depender del disco del líder.

![Monitoreo de CPU, iowait y disco del líder](../resultados/grafica_monitoreo.png)

## 5. Tolerancia a fallos

- **Drain** (`kubectl drain hpc-worker2 --ignore-daemonsets --delete-emptydir-data`, 3 tareas): el nodo quedó
  `SchedulingDisabled` y su pod recibió SIGTERM con 5 s de gracia (`terminationGracePeriodSeconds: 5`). Como
  cada pod tarda ~6 s, terminó dentro de la gracia y su índice quedó completo. Job 3/3, 100 fotos, 0 errores.
- **Apagado** de `hpc-worker2` (`sudo poweroff`): a los ~50 s el nodo pasó a `NotReady` y su pod (índice 1) quedó
  en `Terminating`. Con el taint `node.kubernetes.io/out-of-service` (apagado no ordenado), Kubernetes lo dio por
  muerto y **el Job creó de nuevo solo el índice 1 en `hpc-worker1`**. Terminó 3/3 en 73 s, 0 errores.
- Por qué funciona: el Job es *Indexed*, así que cada índice es una tarea independiente con su propia parte de
  fotos. Los índices que ya terminaron no se repiten (sus `part-XXXX` ya están en el NFS). `backoffLimitPerIndex: 2`
  permite reintentar solo el índice afectado. Como el volumen es ReadWriteMany, el pod nuevo lee las mismas fotos y
  escribe en la misma carpeta desde cualquier nodo. Evidencias: `examen/evidencias/09-prueba-fallo-*.txt`.

## 6. Costo y limpieza (Ruta B)

3 instancias `c7i-flex.large` (0.0848 USD/h cada una) + 3 IPv4 públicas (0.005 USD/h) + 3 discos gp3 de 30 GB.
Costo aproximado: **≈ 0.28 USD por hora de clúster encendido**. El cálculo final (horas reales × precio) y la
verificación de que se borraron todos los recursos quedan en `examen/evidencias/99-costo.md` y
`examen/evidencias/99-recursos-borrados.txt`, generados por `examen/scripts/aws/99-borrar-todo.sh` al terminar la
defensa en vivo. Todo se cubre con los créditos del plan gratuito de AWS.
