# Análisis: kind vs. clúster real

Dataset DIV2K validación (100 fotos 2K), 16 tareas, 3 repeticiones por punto. S y E de cada entorno se calculan contra su propio T(1).

## T(p), S(p) y E(p)

| Entorno | Estrategia | p | T(p) [s] | desv. [s] | S(p) | E(p) | fotos/s | T − Σtᵢ/p [s] | I |
|---|---|---|---|---|---|---|---|---|---|
| kind (1 laptop) | block | 1 | 131.0 | 14.9 | 1.00 | 1.00 | 0.76 | 71.3 | 1.26 |
| kind (1 laptop) | block | 2 | 68.7 | 11.2 | 1.91 | 0.95 | 1.46 | 32.5 | 1.20 |
| kind (1 laptop) | block | 4 | 35.7 | 5.5 | 3.67 | 0.92 | 2.80 | 16.8 | 1.21 |
| kind (1 laptop) | block | 8 | 22.3 | 1.5 | 5.87 | 0.73 | 4.48 | 10.2 | 1.29 |
| kind (1 laptop) | lpt | 1 | 125.7 | 13.6 | 1.00 | 1.00 | 0.80 | 70.1 | 1.24 |
| kind (1 laptop) | lpt | 2 | 68.0 | 2.6 | 1.85 | 0.92 | 1.47 | 33.3 | 1.13 |
| kind (1 laptop) | lpt | 4 | 38.0 | 7.0 | 3.31 | 0.83 | 2.63 | 18.2 | 1.15 |
| kind (1 laptop) | lpt | 8 | 23.7 | 5.1 | 5.31 | 0.66 | 4.23 | 10.1 | 1.12 |
| clúster real (AWS) | block | 1 | 77.0 | 0.0 | 1.00 | 1.00 | 1.30 | 59.4 | 1.21 |
| clúster real (AWS) | block | 2 | 35.3 | 0.6 | 2.18 | 1.09 | 2.83 | 26.7 | 1.22 |
| clúster real (AWS) | block | 4 | 19.3 | 0.6 | 3.98 | 1.00 | 5.17 | 14.2 | 1.45 |
| clúster real (AWS) | block | 6 | 15.0 | 0.0 | 5.13 | 0.86 | 6.67 | 11.0 | 1.29 |
| clúster real (AWS) | block | 8 | 13.0 | 0.0 | 5.92 | 0.74 | 7.69 | 8.8 | 1.25 |
| clúster real (AWS) | lpt | 1 | 76.0 | 0.0 | 1.00 | 1.00 | 1.32 | 58.5 | 1.17 |
| clúster real (AWS) | lpt | 2 | 35.7 | 2.1 | 2.13 | 1.07 | 2.80 | 27.0 | 1.18 |
| clúster real (AWS) | lpt | 4 | 20.0 | 1.0 | 3.80 | 0.95 | 5.00 | 14.8 | 1.22 |
| clúster real (AWS) | lpt | 6 | 15.7 | 1.5 | 4.85 | 0.81 | 6.38 | 11.6 | 1.26 |
| clúster real (AWS) | lpt | 8 | 13.3 | 0.6 | 5.70 | 0.71 | 7.50 | 9.1 | 1.32 |

![kind vs clúster](grafica_kind_vs_cluster.png)

`T − Σtᵢ/p` es lo que tarda el Job por encima de un reparto perfecto del cómputo entre p pods: desbalance, programar pods, arrancar contenedores, montar el volumen y listar la carpeta.

## ¿Cuántas fotos por segundo?

- **kind (1 laptop)**: máximo 4.48 fotos/s (block, p = 8, T = 22.3 s).
- **clúster real (AWS)**: máximo 7.69 fotos/s (block, p = 8, T = 13.0 s).
- Núcleos del clúster real: 6.

## Velocidad de un núcleo (milisegundos por megapíxel, lectura incluida)

| Entorno | mediana [ms/MP] | p90 [ms/MP] | fotos medidas |
|---|---|---|---|
| kind | 237.3 | 402.0 | 3600 |
| clúster real | 69.3 | 118.9 | 3000 |

Un núcleo del clúster tarda **0.29×** lo que uno de la laptop por megapíxel.

- Sobrecosto promedio T − Σtᵢ/p en kind (1 laptop): 32.8 s; listar la carpeta: 241 ms por pod.
- Sobrecosto promedio T − Σtᵢ/p en clúster real (AWS): 24.1 s; listar la carpeta: 3 ms por pod.

## Arranque con y sin la imagen

| Nodo | sin imagen [s] | con imagen [s] |
|---|---|---|
| hpc-lider | 1.0 | 0.7 |
| hpc-worker1 | 1.0 | 0.0 |
| hpc-worker2 | 0.7 | 0.3 |

Promedio: **0.9 s sin imagen** vs. **0.3 s con imagen**; la descarga desde GHCR (68.0 MB) se lleva 0.4 s. En el barrido la imagen ya estaba en todos los nodos (precalentada), así que T(p) no incluye descargas; en la demostración (primera corrida) sí.

![arranque](grafica_arranque.png)

## Cuello de botella

**Red (worker → líder):**

| Nodo | ancho de banda [Gbit/s] | latencia [ms] |
|---|---|---|
| hpc-worker1 | 9.53 | 0.296 |
| hpc-worker2 | 4.965 | 0.294 |

**Lectura de las fotos (sin caché):**

| Medición | segundos | MB/s |
|---|---|---|
| disco_local_lider | 2.505 | 179.4 |
| nfs_desde_worker_sin_cache | 2.810 | 160.0 |
| nfs_desde_worker_cache_servidor | 0.386 | 1164.5 |

**Job monitoreado:** cb-lpt-p6 (p = 6, T = 16 s). Promedios solo de los intervalos con el nodo trabajando:

| Nodo | CPU ocupada [%] | iowait [%] | steal [%] |
|---|---|---|---|
| hpc-lider | 57 | 12.3 | 0.1 |
| hpc-worker1 | 64 | 4.9 | 0.0 |
| hpc-worker2 | 58 | 1.3 | 0.0 |

Disco del líder (nvme0n1): %util máximo 76 %, promedio 17 %, lectura máxima 12.5 MB/s.
El Job leyó 450 MB por NFS en 16 s → 28.1 MB/s en promedio.

![monitoreo](grafica_monitoreo.png)

**Lectura automática de los datos:**

- Ningún recurso saturado (CPU 60 %, iowait 6.2 %, disco 76 %): el tiempo se va en sobrecosto de orquestación (arranque de pods, red).

