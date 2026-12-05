#!/usr/bin/env bash
# dotfiles.sh — copia los dotfiles de Ink en ~ con copia de seguridad, o restaura una copia.
#
# Uso:
#   ./dotfiles.sh                 copia los dotfiles (lo existente se respalda)
#   ./dotfiles.sh --dry-run       muestra lo que haría sin tocar nada
#   ./dotfiles.sh --restore       restaura la última copia ~/.ink-backup-*
#   ./dotfiles.sh --restore DIR   restaura una copia concreta
#   ./dotfiles.sh --help
#
# Variables: INK_YES=1 (sin preguntas) · INK_NO_RELOAD=1 (no reinicia waybar/mako ni recarga labwc)
#
# · Lo que ya existía se mueve a ~/.ink-backup-FECHA/ (nada se borra).
# · Si un directorio de destino era un enlace simbólico, se respalda el enlace
#   y se crea un directorio real: nunca se modifica el tema original al que apuntaba.
# · Los archivos idénticos no se tocan (se conserva su permiso de ejecución).
# · --restore respalda primero lo que hay ahora: tampoco se pierde nada al volver atrás.
set -euo pipefail

BASE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=lib/comun.sh
. "$BASE/lib/comun.sh"
# shellcheck source=lib/dotfiles.sh
. "$BASE/lib/dotfiles.sh"

AYUDA() {
    cat <<EOF
${C_NEGRITA}dotfiles.sh — dotfiles de Ink${C_RESET}

  $0                 Copia los dotfiles en \$HOME y respalda lo anterior.
  $0 --dry-run       Muestra los cambios sin tocar nada.
  $0 --restore       Restaura la última copia ~/.ink-backup-*.
  $0 --restore DIR   Restaura una copia concreta.
  $0 --help          Muestra esta ayuda.

Variables:
  INK_YES=1          No pregunta nada (teclado y avisos).
  INK_NO_RELOAD=1    No reinicia waybar/mako ni recarga labwc.
EOF
}

RESTORE=0
RDIR=""
while [ "$#" -gt 0 ]; do
    case "$1" in
        --dry-run|-n)
            export INK_DRY_RUN=1
            ;;
        --restore)
            RESTORE=1
            # Ruta opcional: solo se toma si no es otra opción.
            if [ "$#" -ge 2 ] && [ "${2#-}" = "$2" ]; then
                RDIR=$2
                shift
            fi
            ;;
        --restore=*)
            RESTORE=1
            RDIR=${1#--restore=}
            ;;
        -h|--help)
            AYUDA
            exit 0
            ;;
        *)
            error "Opción desconocida: $1"
            AYUDA >&2
            exit 1
            ;;
    esac
    shift
done

if [ "$RESTORE" = 1 ]; then
    restaurar_dotfiles "$HOME" "$RDIR"
    [ "${INK_DRY_RUN:-0}" = 1 ] || recargar_sesion_ink
    exit 0
fi

desplegar_dotfiles "$HOME" "$(id -un)"

# Teclado: solo se pregunta si el archivo de entorno se acaba de instalar.
env_file="$HOME/.config/labwc/environment"
if [ "${INK_DRY_RUN:-0}" != 1 ] && [ "$INK_ENV_NUEVO" = 1 ] \
   && [ -t 0 ] && [ "${INK_YES:-0}" != 1 ]; then
    cur=$(sed -n 's/^XKB_DEFAULT_LAYOUT=//p' "$env_file")
    read -rp "Distribución de teclado del escritorio (ej.: latam, es, us, gb, br, fr, de) [${cur:-latam}]: " kb || kb=""
    kb=${kb:-${cur:-latam}}
    if [ "$kb" != "$cur" ]; then
        layouts=$(localectl list-x11-keymap-layouts 2>/dev/null || true)
        if [[ $kb =~ ^[a-z0-9_]+$ ]] && { [ -z "$layouts" ] || grep -qx -- "$kb" <<<"$layouts"; }; then
            sed -i "s/^XKB_DEFAULT_LAYOUT=.*/XKB_DEFAULT_LAYOUT=$kb/" "$env_file"
            if [ "$kb" = latam ]; then
                grep -q '^XKB_DEFAULT_VARIANT=' "$env_file" || echo 'XKB_DEFAULT_VARIANT=deadtilde' >> "$env_file"
            else
                sed -i '/^XKB_DEFAULT_VARIANT=/d' "$env_file"   # la variante «deadtilde» es solo de latam
            fi
            ok "Teclado: $kb (se puede cambiar luego en ~/.config/labwc/environment)"
        else
            aviso "«$kb» no es una distribución válida: se deja $cur (lista: localectl list-x11-keymap-layouts)."
        fi
    fi
fi

configurar_estado_ink "$HOME" "$(id -un)"
[ "${INK_DRY_RUN:-0}" = 1 ] || recargar_sesion_ink
