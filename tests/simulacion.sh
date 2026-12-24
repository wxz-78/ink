#!/usr/bin/env bash
# tests/simulacion.sh — recorre el asistente y escribe la configuración del chroot sin tocar
# ningún disco: todo lo que lee el hardware está sustituido y se escribe en un temporal.
set -Eeuo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT

# shellcheck source=/dev/null
{ . lib/comun.sh; . lib/sistema.sh; . lib/asistente.sh; }

seleccionar_disco() { DISCO=/dev/simulado; }
detectar_gpu() { echo intel; }
detectar_microcodigo() { echo intel-ucode; }
lsblk() { echo 100G; }

# Misma función del instalador, redirigida al temporal
eval "$(declare -f escribir_env_chroot | sed "s#/mnt/#$tmp/#g")"
mkdir -p "$tmp/root"

for luks in 0 1; do
    INK_YES=1 INK_PASSWORD=x INK_LUKS=$luks INK_LUKS_PASSPHRASE=y
    asistente_instalacion >/dev/null
    PARTICION_ESP=/dev/simulado1 PARTICION_RAIZ=/dev/simulado2 ROOT_UUID=1111
    escribir_env_chroot
    # cada variable INK_* que chroot.sh exige (sin valor por defecto) tiene que llegar
    while read -r v; do
        grep -q "^export $v=" "$tmp/root/ink-installer.env" || { echo "falta $v" >&2; exit 1; }
    done < <(sed -nE 's/^[A-Z_]+=\$(INK_[A-Z_]+)$/\1/p' lib/chroot.sh)
    unset MICROCODIGO DISCO
done
