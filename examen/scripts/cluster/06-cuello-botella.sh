#!/usr/bin/env bash
# Parte 4 (en el líder): mediciones para encontrar el cuello de botella.
#   A. Red: ancho de banda (iperf3) y latencia (ping) de cada worker al líder.
#   B. Almacenamiento: leer las 100 fotos (sin caché) del disco local del líder vs. por NFS desde un worker.
#   C. Un Job con parallelism = núcleos del clúster mientras se registra cada 2 s en TODOS los nodos:
#        mpstat  -> %usr, %iowait, %steal (steal = CPU que Azure le quita a una VM burstable sin créditos)
#        iostat  -> %util del disco del líder (el que sirve el NFS)
#        kubectl top nodes
# Resultado: examen/resultados/monitoreo/*  (lo resume scripts/analyze_cluster.py)
source "$(dirname "$0")/comun.sh"
cargar_dataset
MON="$RES/monitoreo"
mkdir -p "$MON"
LIDER_N="$(hostname)"
mapfile -t WORKERS_N < <(nodos | grep -v "^$LIDER_N$")
FOTOS="$DATOS_DIR/entrada/$CARPETA"

echo "== A. Red =="
pkill iperf3 || true
iperf3 -s -D
sleep 1
echo "nodo,ancho_banda_gbps,latencia_ms" > "$MON/red.csv"
for w in "${WORKERS_N[@]}"; do
  GBPS="$(en_nodo "$w" "iperf3 -c $IP_LIDER -t 10 -J" | "$PY" -c 'import json,sys; print(round(json.load(sys.stdin)["end"]["sum_received"]["bits_per_second"]/1e9, 3))')"
  LAT="$(en_nodo "$w" "ping -c 20 -q $IP_LIDER" | awk -F/ '/rtt|round-trip/ {print $5}')"
  echo "$w,$GBPS,$LAT" >> "$MON/red.csv"
  echo "  $w -> líder: $GBPS Gbit/s, latencia $LAT ms"
done
pkill iperf3 || true

echo "== B. Lectura de las fotos: disco local del líder vs. NFS desde un worker =="
BYTES="$(du -sb "$FOTOS" | cut -f1)"
leer() {  # leer NODO RUTA -> milisegundos en leer todas las fotos (vacía la caché de ese nodo antes)
  en_nodo "$1" "sync; echo 3 | sudo tee /proc/sys/vm/drop_caches >/dev/null; \
    s=\$(date +%s%N); cat '$2'/*.png > /dev/null; e=\$(date +%s%N); echo \$(( (e - s) / 1000000 ))"
}
W="${WORKERS_N[0]}"
MNT="/mnt/medicion/entrada/$CARPETA"
en_nodo "$W" "sudo mkdir -p /mnt/medicion && (mountpoint -q /mnt/medicion || sudo mount -t nfs $IP_LIDER:$NFS_DIR /mnt/medicion)"
MS_LOCAL="$(leer "$LIDER_N" "$FOTOS")"                 # disco del líder, sin caché
sudo sh -c 'sync; echo 3 > /proc/sys/vm/drop_caches'   # vacía también la caché del servidor NFS
MS_NFS_FRIO="$(leer "$W" "$MNT")"                      # red + disco del líder
MS_NFS_RED="$(leer "$W" "$MNT")"                       # el líder ya las tiene en RAM: solo red
en_nodo "$W" "sudo umount /mnt/medicion"
{
  echo "medicion,segundos,mb_por_segundo"
  for par in "disco_local_lider:$MS_LOCAL" "nfs_desde_worker_sin_cache:$MS_NFS_FRIO" \
             "nfs_desde_worker_cache_servidor:$MS_NFS_RED"; do
    awk -v n="${par%%:*}" -v ms="${par#*:}" -v b="$BYTES" \
      'BEGIN {printf "%s,%.3f,%.1f\n", n, ms/1000, (b/1e6)/(ms/1000)}'
  done
} > "$MON/almacenamiento.csv"
column -s, -t < "$MON/almacenamiento.csv"
echo "  ($((BYTES / 1000000)) MB en $NUM_FOTOS fotos)"

echo "== C. Job con monitoreo (parallelism = núcleos) =="
P="$(nucleos_totales)"
for n in $(nodos); do
  en_nodo "$n" "pkill -x mpstat; pkill -x iostat; \
    nohup env S_TIME_FORMAT=ISO LC_ALL=C mpstat 2 > /tmp/mpstat.txt 2>&1 & \
    nohup env S_TIME_FORMAT=ISO LC_ALL=C iostat -dx 2 > /tmp/iostat.txt 2>&1 &" </dev/null
done
echo "timestamp,nodo,cpu_milicores,cpu_pct,mem_mi" > "$MON/kubectl_top.csv"
JOB="cb-lpt-p$P"
aplicar_job "$JOB" "$P" 16 lpt 0 -1 0
while [[ -z "$(estado_job "$JOB")" ]]; do
  kubectl top nodes --no-headers 2>/dev/null | awk -v t="$(date -u +%FT%TZ)" \
    '{gsub("m","",$2); gsub("%","",$3); gsub("Mi","",$4); print t","$1","$2","$3","$4}' >> "$MON/kubectl_top.csv" || true
  sleep 2
done
T="$(t_job "$JOB")"
echo "  Job $JOB: T = $T s"
for n in $(nodos); do
  en_nodo "$n" "pkill -x mpstat; pkill -x iostat; true"
  en_nodo "$n" "cat /tmp/mpstat.txt" > "$MON/mpstat-$n.txt"
  en_nodo "$n" "cat /tmp/iostat.txt" > "$MON/iostat-$n.txt"
done
"$PY" "$APP/merge.py" "$DATOS_DIR/salida/$JOB" --json-only > "$MON/job-summary.json"
echo "{\"job\": \"$JOB\", \"parallelism\": $P, \"T_segundos\": $T, \"lider\": \"$LIDER_N\"}" > "$MON/job.json"
kubectl delete job "$JOB" --wait=true >/dev/null

echo
echo "Mediciones en $MON. Resumen: python3 scripts/analyze_cluster.py"
