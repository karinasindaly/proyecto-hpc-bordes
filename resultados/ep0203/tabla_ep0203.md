| Modelo | p | T(p) media [s] | desv. [s] | S(p) | E(p) | f (Amdahl) |
|---|---|---|---|---|---|---|
| Secuencial | 1 | 22.38 | 0.81 | 1.00 | 1.00 | — |
| Multiprocessing | 1 | 19.91 | 0.26 | 1.12 | 1.12 | — |
| Multiprocessing | 2 | 11.07 | 0.31 | 2.02 | 1.01 | 1.011 |
| Multiprocessing | 4 | 7.55 | 0.28 | 2.96 | 0.74 | 0.884 |
| Multiprocessing | 8 | 8.97 | 0.73 | 2.50 | 0.31 | 0.685 |
| Kubernetes (cyclic) | 1 | 126.33 | 9.29 | 1.00 | 1.00 | — |
| Kubernetes (cyclic) | 2 | 64.67 | 7.51 | 1.95 | 0.98 | 0.976 |
| Kubernetes (cyclic) | 4 | 34.00 | 4.58 | 3.72 | 0.93 | 0.974 |
| Kubernetes (cyclic) | 8 | 22.00 | 1.00 | 5.74 | 0.72 | 0.944 |

f ajustada (multiprocessing, p<=4 nucleos fisicos visibles): **0.891**  
f ajustada (Kubernetes, p=1..8): **0.947**  
Multiprocessing: todas las corridas tienen la misma huella MD5 que la secuencial: **True**  
Kubernetes: 3600 fotos comparadas, diferencia maxima en proporcion de bordes: **0.00000**
