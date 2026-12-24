#!/usr/bin/env bash
# dotfiles.sh — copia los dotfiles de Ink en ~ con copia de seguridad, o restaura una copia.
#
# Uso:
#   ./dotfiles.sh                 copia los dotfiles (lo existente se respalda)
#   ./dotfiles.sh --dry-run       muestra lo que haría sin tocar nada
#   ./dotfiles.sh --restore       restaura la última copia ~/.ink-backup-*
#   ./dotfiles.sh --restore DIR   restaura una copia concreta
#   ./dotfiles.sh --list          lista las copias disponibles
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
  $0 --list          Lista las copias de seguridad disponibles.
  $0 --help          Muestra esta ayuda.

Variables:
  INK_YES=1          No pregunta nada (teclado y avisos).
  INK_NO_RELOAD=1    No reinicia waybar/mako ni recarga labwc.
EOF
}

RESTORE=0
LIST=0
RDIR=""
while [ "$#" -gt 0 ]; do
    case "$1" in
        --dry-run|-n)
            export INK_DRY_RUN=1
            ;;
        --list|-l)
            LIST=1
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

if [ "$LIST" = 1 ] && [ "$RESTORE" = 1 ]; then
    error "Usa --list o --restore, no ambos a la vez."
    exit 1
fi

if [ "$LIST" = 1 ]; then
    titulo "Copias de seguridad de Ink"
    mostrar_copias_ink "$HOME" || true
    exit 0
fi

if [ "$RESTORE" = 1 ]; then
    restaurar_dotfiles "$HOME" "$RDIR"
    [ "${INK_DRY_RUN:-0}" = 1 ] || recargar_sesion_ink
    exit 0
fi

desplegar_dotfiles "$HOME" "$(id -un)"

# Teclado: solo se pregunta si el archivo de entorno se acaba de instalar.
preguntar_teclado_escritorio "$HOME"

configurar_estado_ink "$HOME" "$(id -un)"
[ "${INK_DRY_RUN:-0}" = 1 ] || recargar_sesion_ink
