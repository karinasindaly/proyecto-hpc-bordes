#!/usr/bin/env bash
# Corre EN UN WORKER. Monta el NFS del líder A MANO (sin Kubernetes) para comprobar que funciona:
# lista las fotos, escribe un archivo de prueba, lo lee de regreso y desmonta.
# Uso: bash probar-montaje-nfs.sh <IP_LIDER> <NFS_DIR>
set -euo pipefail
IP_LIDER="$1"
NFS_DIR="$2"
PUNTO=/mnt/prueba-nfs

echo "\$ showmount -e $IP_LIDER"
showmount -e "$IP_LIDER"
echo
echo "\$ sudo mount -t nfs $IP_LIDER:$NFS_DIR $PUNTO"
sudo mkdir -p "$PUNTO"
sudo mount -t nfs "$IP_LIDER:$NFS_DIR" "$PUNTO"
echo
echo "\$ mount | grep $PUNTO"
mount | grep "$PUNTO"
echo
echo "\$ df -h $PUNTO"
df -h "$PUNTO"
echo
echo "\$ ls $PUNTO"
ls -la "$PUNTO"
echo
ARCHIVO="$PUNTO/salida/prueba-$(hostname).txt"
echo "\$ echo ... > $ARCHIVO && cat $ARCHIVO"
echo "Escrito desde $(hostname) el $(date -u +%FT%TZ)" > "$ARCHIVO"
cat "$ARCHIVO"
rm -f "$ARCHIVO"
echo
echo "\$ sudo umount $PUNTO"
sudo umount "$PUNTO"
echo "Montaje NFS correcto desde $(hostname)."
