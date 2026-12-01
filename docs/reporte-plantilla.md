# Reporte técnico — Detección de bordes por lotes con Jobs indexados en Kubernetes

**Dataset DIV2K (validación)** · Karina Sindaly Pérez Lumbreras (trabajo individual)
Cómputo de Alto Rendimiento — Dr. José Javier Moya Moya — Universidad Politécnica de Querétaro

> Plantilla: reemplacen todo lo que está entre [corchetes] con sus datos. Máximo 6 páginas.

## 1. Arquitectura

- Clúster kind con 1 control-plane y 3 workers en una laptop con [CPU, núcleos, RAM, recursos dados a Docker].
- `datos/` montada en `/data` de los 3 nodos; los pods la usan con `hostPath`.
- Job indexado: `completions: 16`, `parallelism: p`, requests 500m CPU / 512 Mi, limits 1 CPU / 1 Gi,
  `backoffLimitPerIndex: 2`.
- Pipeline por foto: escala de grises → gaussiano 5×5 → Sobel → umbral (media + 1.5σ).
- Flujo: descarga → Job indexado (16 pods) → part-XXXX.csv/json → merge.py → analyze.py.
- [Insertar diagrama y la salida de `kubectl get pods -o wide` de la fase 2]

**Dataset:** 100 PNG, [rango de resoluciones] y [rango de tamaños en MB]. Con 16 tareas, cada índice
recibe 6 o 7 fotos.

## 2. Resultados de rendimiento

Pegar `resultados/tabla_rendimiento.md`:

| Estrategia | p | T(p) [s] | desv. [s] | S(p) | E(p) | f | I |
|---|---|---|---|---|---|---|---|
| [ ... ] | | | | | | | |

[Insertar grafica_speedup.png y grafica_eficiencia.png]

Interpretación: [¿qué estrategia logra el mayor S(8)? ¿Cómo cae E(p) al subir p? ¿f crece o baja con p,
y qué indica eso sobre la parte serial (arranque de pods, listado, lectura del disco compartido)?]

## 3. Análisis del desbalance

[Insertar grafica_desbalance.png y comparar I promedio de block, cyclic y lpt]

[Con `resultados/summaries/<job>.json`: indicar qué índice fue el más lento en block y qué fotos le
tocaron (ver `<job>.resultados.csv`)]

## 4. Prueba de fallos

[Fragmento de `resultados/prueba_fallo.txt`: el índice 3 aparece con un pod Error y otro Completed;
en `kubectl describe job` se ven los eventos y el conteo de reintentos por índice]

Con `backoffLimitPerIndex` cada índice tiene su propio contador de reintentos: solo se repite el índice
que falló, sin volver a procesar las fotos de los demás.

## 5. Preguntas de análisis

**1. ¿Por qué repartir el mismo número de fotos no garantiza que todos terminen al mismo tiempo?**
[El costo depende de los píxeles de cada foto, no del número de fotos. Indicar los índices más lentos de
block, sus fotos y megapíxeles.]

**2. ¿El tamaño del archivo es un buen estimador del costo?**
[Usar `resultados/correlaciones.md` y `costo_por_foto.png`: r(MB, ms) vs r(MP, ms). En PNG el tamaño
depende de qué tan comprimible es la imagen (texturas vs. cielos lisos), mientras que el pipeline
recorre todos los píxeles por igual. Si r(MP) > r(MB), LPT por bytes no es el criterio ideal.]

**3. Con parallelism = 8 y menos de 8 núcleos, ¿qué pasa con E(p)? ¿Y sin limits de CPU?**
[Con menos núcleos que pods, los pods compiten por CPU y E(8) baja. Dar el valor medido. Sin limits,
cada pod podría usar más de 1 CPU cuando hay núcleos libres: con p bajo mejora T(p), pero con p alto la
contención aumenta y el tiempo de cada pod varía más.]

**4. ¿Cuánto tiempo se va en arrancar pods y en listar la carpeta?**
[Promedio de `list_seconds` (columna list_seconds_promedio de tiempos.csv). Comparar el `startTime`
del Job (`summaries/<job>.job.json`) con el `inicio` más temprano de los pods (`summaries/<job>.json`).]

**5. Job indexado vs. arreglo de trabajos de Slurm (`--array`)**
Se parecen en que ambos lanzan el mismo programa N veces y cada instancia recibe un índice
(`JOB_COMPLETION_INDEX` en Kubernetes, `SLURM_ARRAY_TASK_ID` en Slurm), con un tope de tareas
simultáneas (`parallelism` en Kubernetes, `--array=0-15%4` en Slurm).
Se diferencian en que Slurm reserva núcleos y nodos de un clúster HPC con cola y prioridades, y ejecuta
procesos directamente sobre el sistema de archivos compartido (Lustre/NFS). Kubernetes ejecuta
contenedores, programa los pods según requests/limits, y el almacenamiento se declara como volúmenes.
Slurm está pensado para trabajos por lotes con colas largas. Kubernetes está pensado sobre todo para servicios
permanentes; para colas y cuotas de lotes necesita complementos como Kueue. Además, en Kubernetes el
reintento por índice es nativo (`backoffLimitPerIndex`), mientras que en Slurm se configura aparte.

## 6. Conclusiones

[3–5 viñetas: mejor estrategia para DIV2K, speedup máximo alcanzado, principal causa de pérdida de
eficiencia, qué cambiarían.]
