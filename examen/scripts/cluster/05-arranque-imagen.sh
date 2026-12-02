#!/usr/bin/env bash
# Parte 3 (en el líder): ¿cuánto tarda en arrancar un pod en un nodo SIN la imagen (primera corrida)
# contra uno que YA la tiene?
# Para cada nodo y repetición:
#   fría     -> se borra la imagen del nodo (k3s crictl rmi) y se lanza un pod fijado a ese nodo
#   caliente -> se lanza otro pod igual con la imagen ya en el nodo
# Resultado: examen/resultados/arranque.csv  (nodo, tipo, repetición, arranque_s, descarga_s, tamaño)
source "$(dirname "$0")/comun.sh"
cargar_dataset
REPS="${REPS:-3}"
CSV="$RES/arranque.csv"
echo "nodo,tipo,repeticion,arranque_s,descarga_s,tamano_imagen_mb" > "$CSV"

for nodo in $(nodos); do
  for rep in $(seq 1 "$REPS"); do
    # Fría: quitar la imagen del containerd de ese nodo
    en_nodo "$nodo" "sudo k3s crictl rmi $IMAGEN >/dev/null 2>&1 || true"
    arranque_en_nodo "$nodo" "arranque-fria-$rep-$nodo"
    read -r A D <<< "$ARRANQUE"
    TAM="$(en_nodo "$nodo" "sudo k3s crictl images -o json" | "$PY" -c '
import json, sys
img = sys.argv[1]
for i in json.load(sys.stdin)["images"]:
    if img in i.get("repoTags", []):
        print(round(int(i["size"]) / 1e6, 1)); break
else:
    print("")' "$IMAGEN")"
    echo "$nodo,fria,$rep,$A,$D,$TAM" >> "$CSV"
    echo "  $nodo fría      rep $rep: arranque $A s (descarga $D s, imagen $TAM MB)"

    # Caliente: la imagen ya está
    arranque_en_nodo "$nodo" "arranque-caliente-$rep-$nodo"
    read -r A D <<< "$ARRANQUE"
    echo "$nodo,caliente,$rep,$A,$D,$TAM" >> "$CSV"
    echo "  $nodo caliente  rep $rep: arranque $A s"
  done
done

{
  echo "Arranque de un pod con y sin la imagen descargada ($REPS repeticiones por nodo)"
  echo
  column -s, -t < "$CSV"
  echo
  "$PY" - "$CSV" <<'EOF'
import csv, sys
from collections import defaultdict
d = defaultdict(list)
for f in csv.DictReader(open(sys.argv[1])):
    d[f["tipo"]].append(float(f["arranque_s"]))
for t in ("fria", "caliente"):
    v = d[t]
    print(f"Promedio {t:9s}: {sum(v)/len(v):6.2f} s  (n={len(v)})")
EOF
} | tee "$EVID/08-arranque-imagen.txt"
