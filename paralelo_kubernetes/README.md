# Versión paralela 2 — Memoria distribuida (Job indexado de Kubernetes)

Este modelo reparte las 100 fotos entre **pods independientes** que corren en varios nodos del clúster
(kind: 1 control-plane + 3 workers). Los pods no comparten memoria: cada uno lee su índice de
`JOB_COMPLETION_INDEX`, procesa su parte y escribe `part-XXXX.csv` en el volumen compartido. Al final
`app/merge.py` une los resultados (patrón *scatter → compute → gather*).

Para no romper los scripts que ya funcionaban, el código de este modelo se quedó en sus carpetas originales:

| Archivo | Qué hace |
|---|---|
| [`../app/worker.py`](../app/worker.py) | Código de cada pod (mismo pipeline que la versión secuencial) |
| [`../app/merge.py`](../app/merge.py) | Une los resultados parciales |
| [`../app/Dockerfile`](../app/Dockerfile) | Imagen `bordes:1.0` |
| [`../k8s/job-template.yaml`](../k8s/job-template.yaml) | Job indexado (`completionMode: Indexed`, `parallelism` = p) |
| [`../scripts/barrido.sh`](../scripts/barrido.sh) | Experimentos p = 1, 2, 4, 8 × 3 repeticiones × 3 estrategias |

Resultados: [`../resultados/tiempos.csv`](../resultados/tiempos.csv) y [`../resultados/summaries/`](../resultados/summaries/).
