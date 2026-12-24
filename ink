#!/usr/bin/env bash
# ink — entrada única a las herramientas del proyecto Ink.
#
#   ./ink                       menú interactivo (recomendado la primera vez)
#   ./ink help                  ayuda agrupada
#   ./ink commands              lista de comandos, para usar desde scripts
#   ./ink install               instalación completa desde el ISO (sudo)
#   ./ink dotfiles [acción]     apply|dry-run|list|restore [COPIA]
#   ./ink packages              paquetes y configuración del sistema (sudo)
#   ./ink postinstall [pasos]   ajustes opcionales, guiados o los indicados
#   ./ink optimize|privacy|cleanup|snapshots|wine   un ajuste concreto
#   ./ink dns|net|doctor|journal                    utilidades del escritorio
#   ./ink check|verify          verificaciones (check no toca nada)
#   ./ink nvim                  Neovim/LazyVim
set -uo pipefail

BASE=$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=lib/comun.sh
. "$BASE/lib/comun.sh"
BIN=$BASE/dotfiles/home/.local/bin

comandos() {
    cat <<'EOF'
Instalación y dotfiles:
  install                  instalación completa desde el ISO (sudo)
  dotfiles [acción]        apply (por defecto) | dry-run | list | restore [COPIA]
  packages                 paquetes y configuración del sistema (sudo)

Ajustes opcionales:
  postinstall [pasos]      todos, o solo los indicados (2 3 5 6)
  optimize [opciones]      memoria, disco, espejos y batería
  privacy [módulo]         DNS privado, MAC, firewall y kernel
  cleanup [--dry-run]      paquetes huérfanos y caché de pacman
  snapshots [--status]     snapper y arranque desde snapshots
  wine                     Wine Staging + DXVK y prefijo listo

Escritorio y diagnóstico:
  dns [list|status|set PERFIL]   Quad9, Cloudflare, Google, AdGuard o auto
  net [check]              IP, puerta, DNS y si va cifrado
  doctor                   revisión de la sesión Ink
  journal [system|user|boot]   errores recientes
  check                    auditoría del proyecto (no modifica el sistema)
  verify                   comprobación tras el primer arranque
  nvim                     instala Neovim/LazyVim y descarga plugins
  piper-voice [--force]    descarga la voz de Piper (es_AR-daniela-high)

Información:
  help                     esta ayuda
  commands                 lista de comandos (salida simple)
EOF
}

ayuda() {
    titulo "Ink · ayuda rápida"
    msg "  ./ink                  abre el menú si no sabes por dónde empezar"
    msg "  ./ink <comando> [args] va directo: p. ej. ./ink dns set cloudflare"
    msg "  ./ink commands         lista completa de comandos"
    linea
    comandos
    linea
    msg "Los scripts numerados (2-optimize.sh, 3-privacy.sh…) siguen funcionando:"
    msg "son los originales; en scripts/ hay alias con nombres claros."
}

cmd_dotfiles() {
    local accion=${1:-apply}
    shift || true
    case "$accion" in
        apply)    "$BASE/install.sh" --dotfiles-only "$@" ;;
        dry-run)  "$BASE/install.sh" --dotfiles-only --dry-run "$@" ;;
        list)     "$BASE/install.sh" --list "$@" ;;
        restore)  "$BASE/install.sh" --restore "$@" ;;
        *) error "Acción desconocida: $accion (usa apply|dry-run|list|restore)"; return 1 ;;
    esac
}

ejecutar() {
    local cmd=${1:-}
    [ "$#" -gt 0 ] && shift
    case "$cmd" in
        ''|-m|--menu|menu)  menu_principal ;;
        install)            sudo "$BASE/install.sh" --full "$@" ;;
        packages)           sudo "$BASE/install.sh" --packages-only "$@" ;;
        postinstall)        "$BASE/postinstall.sh" "$@" ;;
        optimize)           "$BASE/scripts/optimize.sh" "$@" ;;
        privacy)            "$BASE/scripts/privacy.sh" "$@" ;;
        cleanup)            "$BASE/scripts/cleanup.sh" "$@" ;;
        snapshots)          "$BASE/scripts/snapshots.sh" "$@" ;;
        wine)               "$BASE/scripts/wine.sh" "$@" ;;
        dotfiles)           cmd_dotfiles "$@" ;;
        dns)                "$BIN/ink-dns" "$@" ;;
        net)                "$BIN/ink-net" "$@" ;;
        doctor)             "$BIN/ink-doctor" "$@" ;;
        journal)            "$BIN/ink-journal" "$@" ;;
        check)              "$BASE/check.sh" "$@" ;;
        verify)             bash "$BASE/herramientas/verificar.sh" "$@" ;;
        nvim)               "$BASE/nvim.sh" "$@" ;;
        piper-voice)        "$BASE/dotfiles/home/.local/bin/ink-piper-voice" "$@" ;;
        help|-h|--help)     ayuda ;;
        commands)           comandos ;;
        *) error "Comando desconocido: $cmd"; msg "Ejecuta «./ink help» para ver las opciones."; return 1 ;;
    esac
}

menu_dotfiles() {
    local op
    while :; do
        titulo "Ink · dotfiles"
        msg "  1) Aplicar (respalda lo que hubiera antes de copiar)"
        msg "  2) Simular (--dry-run; no toca nada)"
        msg "  3) Listar copias de seguridad"
        msg "  4) Restaurar la última copia"
        msg "  5) Volver"
        linea
        op=$(preguntar "Elige una opción" "1")
        case "$op" in
            1) ejecutar dotfiles apply;   break ;;
            2) ejecutar dotfiles dry-run; break ;;
            3) ejecutar dotfiles list;    break ;;
            4) ejecutar dotfiles restore; break ;;
            5) break ;;
            *) aviso "Elige del 1 al 5." ;;
        esac
    done
}

menu_diagnostico() {
    local op
    while :; do
        titulo "Ink · red y diagnóstico"
        msg "  1) Cambiar DNS (ink-dns)"
        msg "  2) Estado de red (ink-net)"
        msg "  3) Revisar la sesión (ink-doctor)"
        msg "  4) Auditar el proyecto (check.sh, sin tocar nada)"
        msg "  5) Verificar el equipo tras reiniciar"
        msg "  6) Errores recientes (journal)"
        msg "  7) Volver"
        linea
        op=$(preguntar "Elige una opción" "1")
        case "$op" in
            1) ejecutar dns;     break ;;
            2) ejecutar net;     break ;;
            3) ejecutar doctor;  break ;;
            4) ejecutar check;   break ;;
            5) ejecutar verify;  break ;;
            6) ejecutar journal; break ;;
            7) break ;;
            *) aviso "Elige del 1 al 7." ;;
        esac
    done
}

menu_principal() {
    local op defecto=2
    [ "${EUID:-$(id -u)}" -eq 0 ] && defecto=1
    while :; do
        titulo "Ink · herramientas"
        msg "  1) Instalar Arch Linux + Ink desde el ISO"
        msg "  2) Dotfiles (aplicar, simular, listar, restaurar)"
        msg "  3) Paquetes y configuración del sistema"
        msg "  4) Ajustes opcionales del escritorio"
        msg "  5) DNS rápido"
        msg "  6) Red y diagnóstico"
        msg "  7) Neovim / LazyVim"
        msg "  8) Ayuda y lista de comandos"
        msg "  9) Salir"
        linea
        op=$(preguntar "Elige una opción" "$defecto")
        case "$op" in
            1) ejecutar install ;;
            2) menu_dotfiles ;;
            3) ejecutar packages ;;
            4) ejecutar postinstall ;;
            5) ejecutar dns ;;
            6) menu_diagnostico ;;
            7) ejecutar nvim ;;
            8) ayuda ;;
            9) return 0 ;;
            *) aviso "Elige del 1 al 9." ;;
        esac
        pausa
    done
}

if [ "$#" -eq 0 ]; then
    menu_principal
    exit 0
fi
ejecutar "$@"
exit $?
