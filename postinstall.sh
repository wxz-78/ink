#!/usr/bin/env bash
# postinstall.sh — ajustes opcionales de Ink, en orden y sin repetir trabajo.
#   ./postinstall.sh             optimize, privacy, snapshots y wine
#   ./postinstall.sh --yes       sin preguntas en snapshots y wine (INK_YES=1)
#   ./postinstall.sh 3 5         solo los pasos indicados, en ese orden
#   ./postinstall.sh privacy 5   lo mismo con nombres legibles (2=optimize, 6=wine)
#
# Se ejecuta como usuario normal: optimize y privacy se reejecutan con sudo;
# snapshots y wine no pueden correr como root (compilan AUR / crean tu prefijo).
set -uo pipefail
cd "$(dirname "$0")" || exit 1

pasos=()
yes=${INK_YES:-0}
for arg in "$@"; do
    case "$arg" in
        -h|--help)  sed -n '2,/^set /{/^set /!p}' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        -y|--yes)   yes=1 ;;
        2|optimize|optimizar)   pasos+=(2) ;;
        3|privacy|privacidad)   pasos+=(3) ;;
        5|snapshots|snap)       pasos+=(5) ;;
        6|wine)                 pasos+=(6) ;;
        *) printf 'Paso desconocido: %s\n' "$arg" >&2
           printf 'Pasos: optimize(2) privacy(3) snapshots(5) wine(6)\n' >&2; exit 1 ;;
    esac
done
[ "${#pasos[@]}" -gt 0 ] || pasos=(2 3 5 6)

if [ "${EUID:-$(id -u)}" -eq 0 ]; then
    printf 'No lo ejecutes como root: snapshots y wine necesitan tu usuario.\n' >&2
    printf 'Lánzalo sin sudo:  ./postinstall.sh\n' >&2
    exit 1
fi

# Una sola autenticación de sudo al principio (solo si hay terminal para la
# contraseña): 2 y 3 se reejecutan con sudo y 5/6 lo usan para instalar paquetes.
if [ -t 0 ] && command -v sudo >/dev/null 2>&1; then
    sudo -v 2>/dev/null || true
fi
export INK_YES=$yes

fallidos=()
for n in "${pasos[@]}"; do
    case "$n" in
        2) script=scripts/optimize.sh;  nombre='Optimización (memoria, disco, espejos y batería)' ;;
        3) script=scripts/privacy.sh;   nombre='Privacidad (DNS, MAC, firewall y kernel)' ;;
        5) script=scripts/snapshots.sh; nombre='Snapshots (snapper y arranque)' ;;
        6) script=scripts/wine.sh;      nombre='Wine (Staging, DXVK y prefijo)' ;;
    esac

    printf '\n\033[1m==> %s\033[0m\n' "$nombre"
    printf '    %s\n' "$script"
    if [ ! -x "$script" ]; then
        printf '    Falta %s (o no es ejecutable).\n' "$script" >&2
        fallidos+=("$n")
        continue
    fi
    if "./$script"; then
        :
    else
        printf '\n[!] %s terminó con error; se continúa con el resto.\n' "$nombre" >&2
        fallidos+=("$n")
    fi
done

printf '\n'
if [ "${#fallidos[@]}" -eq 0 ]; then
    printf '\033[32m✔ Ajustes opcionales terminados.\033[0m\n'
else
    printf '\033[33m%d paso(s) con errores: %s\033[0m\n' "${#fallidos[@]}" "${fallidos[*]}"
    printf 'Vuelve a ejecutar solo esos:  ./postinstall.sh %s\n' "${fallidos[*]}"
    exit 1
fi
