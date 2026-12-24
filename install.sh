#!/usr/bin/env bash
# install.sh — instalador guiado de Arch Linux + escritorio Ink.
#
# Uso:
#   sudo ./install.sh                  Menú interactivo
#   sudo ./install.sh --full           Instalación completa desde el ISO de Arch
#   ./install.sh --dotfiles-only       Solo dotfiles (Arch ya instalado)
#   ./install.sh --dotfiles-only --dry-run   Simula la copia de dotfiles
#   ./install.sh --restore [CARPETA]   Restaura una copia de dotfiles
#   ./install.sh --list                Lista las copias de dotfiles disponibles
#   sudo ./install.sh --packages-only  Instalar/actualizar paquetes en un Arch existente
#   ./install.sh --postinstall         Ajustes opcionales (2, 3, 5 y 6) en orden
#   ./install.sh --check               Verifica el proyecto sin tocar el sistema
#   ./install.sh --help                Ayuda

set -Eeuo pipefail

MODO=""
DRY_RUN=0
RDIR=""
LUKS=0
LUKS_PASSPHRASE=""
LUKS_UUID=""

BASE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=lib/comun.sh
. "$BASE/lib/comun.sh"
# shellcheck source=lib/paquetes.sh
. "$BASE/lib/paquetes.sh"
# shellcheck source=lib/dotfiles.sh
. "$BASE/lib/dotfiles.sh"
# shellcheck source=lib/sistema.sh
. "$BASE/lib/sistema.sh"
# shellcheck source=lib/asistente.sh
. "$BASE/lib/asistente.sh"

trap 'error "El instalador se detuvo en ${BASH_SOURCE[0]##*/}, línea $LINENO."; info "Puedes volver a ejecutar ./install.sh --full."' ERR

AYUDA() {
    cat <<EOF
${C_NEGRITA}Instalador de Arch Linux + Ink${C_RESET}

  sudo $0 --full             Instalación completa desde el ISO de Arch Linux.
  $0 --dotfiles-only         Copia los dotfiles de Ink en tu usuario actual.
  $0 --dotfiles-only --dry-run  Muestra qué copiaría, sin tocar nada.
  $0 --restore [CARPETA]     Restaura la última copia (o una concreta).
  $0 --list                  Lista las copias de seguridad de los dotfiles.
  sudo $0 --packages-only    Instala/actualiza los paquetes en un Arch ya instalado.
  $0 --postinstall           Ejecuta los ajustes opcionales 2, 3, 5 y 6 en orden.
  $0 --check                 Verifica el proyecto (sintaxis, configs y pruebas).
  $0 --help                  Muestra esta ayuda.

El modo completo:
  · Pide solo disco y cuenta; el resto se revisa y se cambia antes de instalar.
  · Desatendido: INK_YES=1 con INK_DISK, INK_CONFIRMAR_BORRADO (misma ruta) e INK_PASSWORD.
  · Exige UEFI e Internet; se ejecuta como root desde el ISO de Arch.
  · Borra el disco elegido: pide escribir BORRAR y luego INSTALAR.
  · Crea GPT + ESP de 1 GiB + btrfs (@, @home, @root, @srv, @cache, @tmp, @log)
    o ext4, zram, systemd-boot/GRUB/Limine, greetd + tuigreet y la sesión labwc de Ink.

El modo --dotfiles-only:
  · No toca el disco ni necesita root (solo sudo para /usr/local/lib/ink).
  · Lo reemplazado se mueve a ~/.ink-backup-FECHA (nada se borra).
  · No escribe a través de enlaces simbólicos y conserva los archivos idénticos.
  · --dry-run enseña exactamente lo que haría antes de aplicar los cambios.

El modo --restore:
  · Devuelve los dotfiles de una copia ~/.ink-backup-*.
  · Antes de restaurar respalda lo que hay ahora: tampoco se pierde nada.

El modo --packages-only:
  · No copia dotfiles; instala paquetes oficiales y de AUR.
  · Puede aplicar la configuración de sistema de Ink (greetd, zram, DNS, sysctl).
  · Se niega a ejecutarse dentro del ISO: para eso está --full.

El modo --postinstall:
  · Ejecuta en orden 2-optimize.sh, 3-privacy.sh, 5-snapshots.sh y 6-wine.sh.
  · Debe lanzarse como tu usuario normal (los scripts piden sudo cuando hace falta).
  · Para elegir pasos o usar --yes: ./postinstall.sh [--yes] [2 3 5 6]

Panel unificado:
  · ./ink abre un menú con todas las herramientas; ./ink help muestra la ayuda.
EOF
}

# Comprueba un valor contra la salida de localectl. Si localectl no está o no
# devuelve nada (ISO mínimo), solo manda la validación de caracteres.
_en_lista_localectl() {
    local valor=$1 lista
    shift
    lista=$("$@" 2>/dev/null || true)
    [ -z "$lista" ] && return 0
    grep -qxF -- "$valor" <<<"$lista"
}

# XKB admite varias distribuciones/variantes separadas por coma: se valida cada
# componente por separado.
_en_lista_xkb() {
    local valor=$1 lista p
    local -a partes
    shift
    lista=$("$@" 2>/dev/null || true)
    [ -z "$lista" ] && return 0
    IFS=, read -r -a partes <<<"$valor"
    for p in "${partes[@]}"; do
        [ -n "$p" ] || return 1
        grep -qxF -- "$p" <<<"$lista" || return 1
    done
}

pedir_zona() {
    local zona
    while :; do
        zona=$(preguntar "Zona horaria" "${ZONA:-America/Bogota}")
        if [[ "$zona" != "" && "$zona" != /* && "$zona" != *..* \
              && "$zona" =~ ^[A-Za-z0-9_+./-]+$ ]] \
           && [ -f "/usr/share/zoneinfo/$zona" ]; then
            printf '%s' "$zona"; return 0
        fi
        aviso "No existe /usr/share/zoneinfo/$zona. Ejemplo válido: America/Bogota"
    done
}

pedir_locale() {
    local loc
    while :; do
        loc=$(preguntar "Locale (idioma)" "${LOCALE:-es_CO.UTF-8}")
        if [[ "$loc" =~ ^[A-Za-z0-9_.@-]+$ && "$loc" != *..* ]] \
           && { [ ! -r /usr/share/i18n/SUPPORTED ] \
                || grep -qxF -- "$loc UTF-8" /usr/share/i18n/SUPPORTED; }; then
            printf '%s' "$loc"; return 0
        fi
        aviso "«$loc» no aparece en /usr/share/i18n/SUPPORTED. Ejemplo: es_CO.UTF-8"
    done
}

pedir_keymap() {
    local k
    while :; do
        k=$(preguntar "Mapa de consola" "us")
        if [[ "$k" =~ ^[A-Za-z0-9_.-]+$ ]] && _en_lista_localectl "$k" localectl list-keymaps; then
            printf '%s' "$k"; return 0
        fi
        aviso "Mapa de consola no válido. Ejemplos: us, es, la-latin1."
    done
}

pedir_xkblayout() {
    local l
    while :; do
        l=$(preguntar "Distribución XKB" "us")
        if [[ "$l" =~ ^[A-Za-z0-9_.-]+(,[A-Za-z0-9_.-]+)*$ ]] \
           && _en_lista_xkb "$l" localectl list-x11-keymap-layouts; then
            printf '%s' "$l"; return 0
        fi
        aviso "Distribución XKB no válida. Ejemplos: us, es, latam o us,ru."
    done
}

pedir_xkbvariant() {
    local v
    while :; do
        v=$(preguntar "Variante XKB (vacío = ninguna)" "")
        [ -z "$v" ] && { printf ''; return 0; }
        if [[ "$v" =~ ^[A-Za-z0-9_.-]+(,[A-Za-z0-9_.-]+)*$ ]] \
           && _en_lista_xkb "$v" localectl list-x11-keymap-variants; then
            printf '%s' "$v"; return 0
        fi
        aviso "Variante XKB no válida (vacío = ninguna). Ejemplo: deadtilde."
    done
}

pedir_usuario() {
    local u
    while :; do
        u=$(preguntar_obligatorio "Nombre de usuario" "${USUARIO:-wxz78}")
        if [ "$u" = root ]; then aviso "No uses «root» como usuario."; continue; fi
        if [[ "$u" =~ ^[a-z_][a-z0-9_-]*$ ]]; then
            printf '%s' "$u"; return 0
        fi
        aviso "Usa minúsculas, números, guion o guion bajo; debe empezar por letra o _."
    done
}

pedir_hostname() {
    local h
    while :; do
        h=$(preguntar_obligatorio "Nombre del equipo (hostname)" "${HOSTNAME:-xyz-90}")
        if [[ "$h" =~ ^[A-Za-z0-9][A-Za-z0-9.-]*$ ]]; then
            printf '%s' "$h"; return 0
        fi
        aviso "Hostname no válido."
    done
}

flujo_instalacion_completa() {
    comprobar_root
    comprobar_uefi
    comprobar_internet
    comprobar_pacstrap

    if ! en_iso_arch; then
        aviso "No parece que estés arrancado desde el ISO de Arch Linux."
        if ! preguntar_si "¿Continuar de todos modos? (solo si sabes lo que haces)" n; then
            info "Instalación cancelada. No se ha tocado nada."
            exit 0
        fi
    fi

    titulo "Instalación completa de Arch Linux + Ink"
    msg "Replica tu escritorio: labwc, Waybar, foot, fuzzel, mako, tema Ink, fish,"
    msg "Neovim, zram, snapshots y greetd. Solo pide disco y cuenta; el resto lo revisas."
    linea

    asistente_instalacion

    configurar_particiones
    montar_sistema
    instalar_base
    copiar_instalador

    if ! ejecutar_chroot; then
        error "La instalación no terminó. /mnt queda montado para que puedas revisar."
        error "Cuando termines: umount -R /mnt"
        exit 1
    fi

    # Fuera del chroot, /etc/resolv.conf ya no es un montaje de arch-chroot.
    # Se enlaza a /run/systemd/resolve/stub-resolv.conf (systemd-resolved) y se
    # respalda lo que hubiera, igual que en --packages-only.
    configurar_resolv_conf /mnt

    desmontar_sistema

    titulo "Instalación terminada"
    ok "Arch Linux + Ink está instalado en $DISCO."
    msg "  1. Quita el USB/ISO."
    msg "  2. Reinicia el equipo."
    msg "  3. Entra con el usuario «$USUARIO»."
    msg "  4. Abre una terminal y ejecuta «nvim» una vez (LazyVim descarga plugins)."
    msg "  5. Ejecuta «ink-doctor» para comprobar la sesión."
    msg "  6. Opcional: «/root/ink-installer/herramientas/verificar.sh» revisa mitigaciones, Wi-Fi y journal."
    linea
}

flujo_solo_dotfiles() {
    requerir_usuario_normal

    export INK_DRY_RUN=$DRY_RUN

    titulo "Solo dotfiles de Ink"
    if [ "$DRY_RUN" = 1 ]; then
        msg "Simulación: se mostrará lo que se copiaría en $HOME, sin cambiar nada."
    else
        msg "Se copiarán los dotfiles en $HOME. Lo que ya exista se moverá a"
        msg "$HOME/.ink-backup-FECHA antes de reemplazarlo."
    fi
    linea

    local usuario_actual home_actual
    usuario_actual=$(id -un)
    home_actual=$HOME

    if [ "$DRY_RUN" != 1 ] && preguntar_si "¿Instalar/actualizar paquetes ahora? (pide sudo)" n; then
        sudo "$BASE/install.sh" --packages-only
    fi

    desplegar_dotfiles "$home_actual" "$usuario_actual"
    if [ "$DRY_RUN" = 1 ]; then
        linea
        info "Simulación terminada: no se ha cambiado nada."
        return 0
    fi

    preguntar_teclado_escritorio "$home_actual"
    configurar_estado_ink "$home_actual" "$usuario_actual"
    instalar_libs_ink || true
    fijar_navegador "$home_actual" "$usuario_actual"
    actualizar_caches_usuario "$home_actual" "$usuario_actual"
    recargar_sesion_ink

    linea
    ok "Listo. Si labwc no se recargó, cierra sesión y vuelve a entrar."
    msg "Si algo falla al iniciar la sesión, revisa ~/.cache/ink/autostart.log"
}

flujo_restaurar_dotfiles() {
    requerir_usuario_normal
    export INK_DRY_RUN=$DRY_RUN

    titulo "Restaurar dotfiles de Ink"
    if [ "$DRY_RUN" = 1 ]; then
        msg "Simulación: se mostrará la restauración, sin cambiar nada."
    else
        msg "Se restaurarán los dotfiles de la copia indicada."
        msg "Lo que hay ahora se respalda antes en ~/.ink-backup-FECHA."
    fi
    linea

    if ! restaurar_dotfiles "$HOME" "$RDIR"; then
        exit 1
    fi

    if [ "$DRY_RUN" = 1 ]; then
        linea
        info "Simulación terminada: no se ha cambiado nada."
        return 0
    fi

    recargar_sesion_ink
    linea
    ok "Copia restaurada. Si algo no se actualiza, cierra sesión y vuelve a entrar."
}

flujo_listar_copias() {
    requerir_usuario_normal

    titulo "Copias de seguridad de Ink"
    msg "Copias disponibles en $HOME:"
    linea
    mostrar_copias_ink "$HOME" || true
}

flujo_postinstalacion() {
    requerir_usuario_normal

    titulo "Ajustes opcionales de Ink"
    msg "Ejecuta en orden los scripts 2, 3, 5 y 6:"
    msg "  · 2-optimize.sh   memoria, disco, espejos y batería"
    msg "  · 3-privacy.sh    DNS privado, MAC estable, firewall y kernel"
    msg "  · 5-snapshots.sh  snapper + snap-pac y menú de arranque"
    msg "  · 6-wine.sh       Wine Staging, DXVK y prefijo listo"
    msg "Cada uno pide sudo solo cuando hace falta y es idempotente."
    linea
    "$BASE/postinstall.sh"
}

flujo_verificar() {
    titulo "Verificación del proyecto Ink"
    msg "Comprueba sintaxis, configuraciones, atajos, paquetes y pruebas."
    msg "No modifica el sistema."
    linea
    "$BASE/check.sh"
}

flujo_solo_paquetes() {
    comprobar_root

    if en_iso_arch; then
        error "Estás en el ISO de Arch Linux. Usa «sudo $0 --full» para instalar."
        error "--packages-only es para un Arch ya instalado y arrancado."
        exit 1
    fi

    titulo "Paquetes de Ink para un Arch existente"
    local user=${SUDO_USER:-}
    if [ -z "$user" ] || [ "$user" = root ]; then
        user=$(preguntar_obligatorio "Usuario que usará AUR y los dotfiles" "$(getent passwd 1000 | cut -d: -f1)")
    fi
    if ! id "$user" >/dev/null 2>&1; then
        error "El usuario «$user» no existe."
        exit 1
    fi
    USUARIO=$user
    HOME_USUARIO=$(getent passwd "$USUARIO" | cut -d: -f6)
    FS=$(findmnt -no FSTYPE / 2>/dev/null || echo ext4)

    elegir_gpu

    # Las listas incluyen lib32-* y wine: sin multilib pacman falla en un Arch recién instalado.
    activar_multilib /etc/pacman.conf

    info "Instalando paquetes para $USUARIO ($HOME_USUARIO)…"
    instalar_oficiales

    crear_sudo_temporal "$USUARIO"
    # Si se interrumpe (Ctrl+C) o falla algo, no debe quedar sudo sin contraseña.
    trap 'quitar_sudo_temporal' EXIT
    if ! instalar_aur "$USUARIO" "$HOME_USUARIO"; then
        aviso "Algún paquete de AUR no se instaló; revisa el mensaje anterior."
    fi
    quitar_sudo_temporal
    trap - EXIT

    if preguntar_si "¿Aplicar también la configuración de sistema de Ink (greetd, zram, DNS, sysctl, udev)?" n; then
        aplicar_configs_sistema
        configurar_servicios
        configurar_snapper
        if preguntar_si "¿Regenerar el initramfs ahora (mkinitcpio -P)?" s; then
            mkinitcpio -P
        fi
    fi

    systemctl daemon-reload >/dev/null 2>&1 || true
    fc-cache -f >/dev/null 2>&1 || true
    ok "Paquetes instalados. Ejecuta «$BASE/install.sh --dotfiles-only» para copiar los dotfiles."
}

menu_principal() {
    titulo "Arch Linux + Ink"
    msg "  1) Instalación completa desde el ISO de Arch (borra un disco)"
    msg "  2) Solo dotfiles y ajustes de usuario (Arch ya instalado)"
    msg "  3) Instalar/actualizar paquetes en un Arch existente"
    msg "  4) Restaurar una copia de dotfiles"
    msg "  5) Verificar el proyecto (sin tocar el sistema)"
    msg "  6) Ajustes opcionales del escritorio (2, 3, 5 y 6)"
    msg "  7) Ver ayuda"
    msg "  8) Listar copias de seguridad de los dotfiles"
    msg "  9) Salir"
    linea

    local opcion defecto=1
    [ "${EUID:-$(id -u)}" -ne 0 ] && defecto=2
    while :; do
        opcion=$(preguntar "Elige una opción" "$defecto")
        case "$opcion" in
            1) flujo_instalacion_completa; exit 0 ;;
            2) flujo_solo_dotfiles; exit 0 ;;
            3) flujo_solo_paquetes; exit 0 ;;
            4) flujo_restaurar_dotfiles; exit 0 ;;
            5) flujo_verificar || exit $?; exit 0 ;;
            6) flujo_postinstalacion || exit $?; exit 0 ;;
            7) AYUDA; exit 0 ;;
            8) flujo_listar_copias; exit 0 ;;
            9) exit 0 ;;
            *) aviso "Elige 1, 2, 3, 4, 5, 6, 7, 8 o 9." ;;
        esac
    done
}

while [ "$#" -gt 0 ]; do
    case "$1" in
        --full|-f)            MODO=full ;;
        --dotfiles-only|-d)   MODO=dotfiles ;;
        --packages-only|-p)   MODO=packages ;;
        --restore)
            MODO=restore
            if [ "$#" -ge 2 ] && [ "${2#-}" = "$2" ]; then
                RDIR=$2
                shift
            fi
            ;;
        --restore=*)          MODO=restore; RDIR=${1#--restore=} ;;
        --list|-l)            MODO=list ;;
        --postinstall)        MODO=postinstall ;;
        --dry-run|-n)         DRY_RUN=1 ;;
        --check)              MODO=check ;;
        --help|-h)            AYUDA; exit 0 ;;
        *)                    error "Opción desconocida: $1"; AYUDA >&2; exit 1 ;;
    esac
    shift
done

if [ "$DRY_RUN" = 1 ] && [ "$MODO" != dotfiles ] && [ "$MODO" != restore ]; then
    error "--dry-run solo se usa con --dotfiles-only o --restore."
    exit 1
fi

case "$MODO" in
    full)        flujo_instalacion_completa ;;
    dotfiles)    flujo_solo_dotfiles ;;
    packages)    flujo_solo_paquetes ;;
    restore)     flujo_restaurar_dotfiles ;;
    list)        flujo_listar_copias ;;
    postinstall) flujo_postinstalacion || exit $? ;;
    check)       flujo_verificar || exit $? ;;
    "")          menu_principal ;;
esac
