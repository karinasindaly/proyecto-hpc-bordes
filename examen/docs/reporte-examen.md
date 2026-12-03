# Reporte del examen: detección de bordes en un clúster real

**Cómputo de Alto Rendimiento** · Docente: José Javier Moya Moya
**Alumna:** Karina Sindaly Pérez Lumbreras · Matrícula 125055536 · IDIA 211 · UPQ
**Ruta:** B (AWS, plan gratuito) · **Dataset:** DIV2K validación, 100 fotos 2K · máx. 4 páginas

> Llena los corchetes con las cifras de `examen/resultados/analisis.md`. Ese archivo ya trae cada
> número calculado. Borra esta nota al final.

## 1. Infraestructura

Clúster k3s con 3 instancias EC2 t3.medium (2 vCPU, 4 GiB, Ubuntu 24.04) en us-east-1: `hpc-lider`,
que es control-plane, servidor NFS y también nodo de trabajo, y los workers `hpc-worker1` y `hpc-worker2`.
En total hay 6 núcleos. Las instancias están en la subred 10.0.1.0/24 de una VPC propia y su grupo de
seguridad solo abre, dentro de la subred, 6443/TCP, 10250/TCP, 8472/UDP, 2049/TCP (más SSH desde la
laptop). La imagen `ghcr.io/karinasindaly/bordes:1.0` es pública y se construye para amd64 y arm64.
Los datos viven en `/srv/datos` del líder y llegan a todos los pods como un PV NFS `ReadWriteMany`.
[Diagrama: copiar el del README o una captura.]

kind, en cambio, corría en [CPU de la laptop, núcleos, RAM, recursos dados a Docker].

## 2. T(p), S(p) y E(p): kind vs. clúster real

[Tabla de `tabla_kind_vs_cluster.md`, solo block y lpt]

[Figura `grafica_kind_vs_cluster.png`]

## 3. ¿Escala mejor o peor el clúster real?

[Respuesta en una frase, con S(4) y E(4) de los dos entornos.]

Explicación con datos:

- **Núcleos totales:** el clúster tiene [6] núcleos y la laptop [n]. Con p > [6] los pods del clúster
  compiten por CPU (o se quedan en Pending), y por eso E(8) = [x] contra [y] en kind.
- **Velocidad por núcleo:** un núcleo de AWS (t3.medium) tarda [x]× lo que uno de la laptop por megapíxel
  ([a] vs. [b] ms/MP). Esto explica que T(1) sea [mayor/menor]: [T1 clúster] s vs. [T1 kind] s.
- **Latencia de red:** iperf3 da [x] Gbit/s y ping [y] ms entre worker y líder. [¿Pesa o no?]
- **Lectura por NFS en vez de disco local:** leer las 100 fotos sin caché tarda [a] s en el disco del
  líder y [b] s por NFS desde un worker ([c] MB/s). El Job solo necesita [d] MB/s, así que [...].
- **Descarga de la imagen:** un pod arranca en [a] s sin la imagen y en [b] s con ella. La diferencia,
  [c] s, solo se paga la primera vez en cada nodo (demo); el barrido usó la imagen precalentada.
- **Sobrecosto de orquestación:** T − Σtᵢ/p promedia [a] s en kind y [b] s en el clúster.

## 4. Throughput y cuello de botella

- El clúster procesa como máximo **[x] fotos/s** ([estrategia], p = [p]); kind llegaba a [y] fotos/s.
- Durante el Job monitoreado (p = [6]): CPU ocupada [a] %, iowait [b] %, steal [c] %, y el disco del
  líder a [d] % de uso como máximo.
- **Conclusión:** el cuello de botella es [CPU de los workers / red / disco del líder], porque [dato].
  [Si hubo steal: el hipervisor le quitó CPU a las instancias t3.]
- ¿Qué lo mejoraría? [instancias no burstable (c6i/m6i), más núcleos por worker, copiar los datos al disco local de
  cada nodo, etc.]

## 5. Tolerancia a fallos (defensa)

Al drenar `[nodo]` a mitad del Job, los índices [i, j] que corrían ahí se desalojaron y el Job los
volvió a crear en [nodos]. Terminó en [T] s con 16/16 partes y 0 errores
(`evidencias/09-prueba-fallo-drain.txt`). [Explicar por qué no se repiten los índices ya terminados y
qué papel juega el NFS.]

## 6. Costo y limpieza

[Tabla de `evidencias/99-costo.md`: horas × precio de cada recurso = total en USD.] Todos los recursos
se borraron el [fecha] (`evidencias/99-recursos-borrados.txt`: instancias `terminated`, VPC y discos inexistentes).
