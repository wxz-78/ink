# shellcheck shell=bash
# lib/comun.sh — utilidades compartidas por el instalador de Ink.
# Se carga con `source`; no se ejecuta solo.

# Colores ANSI: en foot toman la paleta Ink; en la consola del ISO siguen legibles.
# NO_COLOR=1 los desactiva (https://no-color.org).
if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then
    C_RESET=$'\033[0m'
    C_NEGRITA=$'\033[1m'
    C_ROJO=$'\033[1;31m'
    C_VERDE=$'\033[0;32m'
    C_AMARILLO=$'\033[0;33m'
    C_AZUL=$'\033[0;34m'
    C_MAGENTA=$'\033[0;35m'
    C_GRIS=$'\033[0;90m'
else
    C_RESET="" C_NEGRITA="" C_ROJO="" C_VERDE="" C_AMARILLO="" C_AZUL="" C_MAGENTA="" C_GRIS=""
fi

msg()  { printf '%s\n' "$*"; }
info() { printf '%s[*]%s %s\n' "$C_AZUL" "$C_RESET" "$*"; }
ok()   { printf '%s[+]%s %s\n' "$C_VERDE" "$C_RESET" "$*"; }
aviso(){ printf '%s[!]%s %s\n' "$C_AMARILLO" "$C_RESET" "$*" >&2; }
error(){ printf '%s[x]%s %s\n' "$C_ROJO" "$C_RESET" "$*" >&2; }
paso() { printf '\n%s::%s %s%s%s\n' "$C_AZUL" "$C_RESET" "$C_NEGRITA" "$*" "$C_RESET"; }

# Sin caja lateral: con tildes, printf cuenta bytes y el borde derecho se descuadraba.
titulo() {
    printf '\n'
    linea
    printf '  %s::%s %s%s%s\n' "$C_AZUL" "$C_RESET" "$C_NEGRITA" "$1" "$C_RESET"
    linea
}

linea() { printf '%s──────────────────────────────────────────────────────────────%s\n' "$C_GRIS" "$C_RESET"; }

pausa() {
    local _ignorar
    read -r -p "Pulsa Enter para continuar… " _ignorar || true
}

# preguntar "texto" "valor_por_defecto" → imprime la respuesta
# Modo no interactivo (INK_YES=1): devuelve el valor por defecto.
preguntar() {
    local texto=$1 defecto=${2:-} respuesta
    if [ "${INK_YES:-0}" = 1 ]; then
        printf '%s' "$defecto"
        return 0
    fi
    if [ -n "$defecto" ]; then
        read -r -p "$texto [$defecto]: " respuesta || respuesta=""
    else
        read -r -p "$texto: " respuesta || respuesta=""
    fi
    printf '%s' "${respuesta:-$defecto}"
}

# preguntar_obligatorio "texto" "defecto" → nunca vacío
preguntar_obligatorio() {
    local texto=$1 defecto=${2:-} respuesta
    while :; do
        respuesta=$(preguntar "$texto" "$defecto")
        [ -n "$respuesta" ] && { printf '%s' "$respuesta"; return 0; }
        aviso "Este valor no puede quedar vacío."
    done
}

# preguntar_si "pregunta" [s|n] → 0 si sí, 1 si no
# Modo no interactivo (INK_YES=1): usa el valor por defecto.
preguntar_si() {
    local pregunta=$1 defecto=${2:-s} pista respuesta
    if [ "${INK_YES:-0}" = 1 ]; then
        case ${defecto,,} in
            s|si|sí|y|yes) return 0 ;;
            *)             return 1 ;;
        esac
    fi
    if [ "$defecto" = n ]; then pista="[s/N]"; else pista="[S/n]"; fi
    while :; do
        read -r -p "$pregunta $pista " respuesta || respuesta="$defecto"
        respuesta=${respuesta:-$defecto}
        case ${respuesta,,} in
            s|si|sí|y|yes) return 0 ;;
            n|no)           return 1 ;;
            *)              aviso "Responde «s» o «n»." ;;
        esac
    done
}

# pedir_clave "texto" [valor_por_defecto] → imprime la contraseña (sin salto de línea)
pedir_clave() {
    local texto=$1 defecto=${2:-} p1 p2
    if [ -n "$defecto" ]; then
        printf '%s [Enter = usar la anterior]: ' "$texto" >&2
    else
        printf '%s: ' "$texto" >&2
    fi
    read -r -s p1 || p1=""
    printf '\n' >&2
    # Enter con valor anterior: se usa tal cual, no hay nada que repetir
    if [ -z "$p1" ] && [ -n "$defecto" ]; then printf '%s' "$defecto"; return 0; fi
    while [ -z "$p1" ]; do
        aviso "La contraseña no puede quedar vacía."
        printf '%s: ' "$texto" >&2
        read -r -s p1 || p1=""
        printf '\n' >&2
    done
    printf 'Repite la contraseña: ' >&2
    read -r -s p2 || p2=""
    printf '\n' >&2
    while [ "$p1" != "$p2" ]; do
        aviso "No coinciden. Inténtalo otra vez."
        printf '%s: ' "$texto" >&2
        read -r -s p1 || p1=""
        printf '\n' >&2
        printf 'Repite la contraseña: ' >&2
        read -r -s p2 || p2=""
        printf '\n' >&2
    done
    printf '%s' "$p1"
}

# confirmar_palabra "BORRAR" "mensaje"
confirmar_palabra() {
    local palabra=$1 mensaje=${2:-} respuesta
    [ -n "$mensaje" ] && aviso "$mensaje"
    read -r -p "Escribe «$palabra» para confirmar: " respuesta || respuesta=""
    [ "$respuesta" = "$palabra" ]
}

comprobar_root() {
    if [ "${EUID:-$(id -u)}" -ne 0 ]; then
        error "Este modo necesita privilegios de root. Ejecuta el instalador con sudo."
        exit 1
    fi
}

comprobar_uefi() {
    if [ ! -d /sys/firmware/efi ]; then
        error "No estás arrancado en modo UEFI. Este instalador usa GPT + UEFI (systemd-boot, GRUB o Limine)."
        error "Entra a la BIOS/UEFI, desactiva CSM/Legacy y vuelve a arrancar el ISO en UEFI."
        exit 1
    fi
    ok "Firmware UEFI detectado."
}

comprobar_internet() {
    info "Comprobando conexión a Internet…"
    if command -v curl >/dev/null 2>&1 && curl -fsS --max-time 12 https://archlinux.org/ >/dev/null 2>&1; then
        ok "Hay conexión."
        return 0
    fi
    if ping -c 1 -W 3 archlinux.org >/dev/null 2>&1; then
        ok "Hay conexión (ping)."
        return 0
    fi
    error "No hay conexión a Internet."
    error "Conéctate con «iwctl» (Wi-Fi) o con un cable y vuelve a ejecutar el instalador."
    exit 1
}

comprobar_pacstrap() {
    local c
    for c in pacstrap arch-chroot genfstab sgdisk wipefs partprobe udevadm \
             mkfs.fat mkfs.ext4 mkfs.btrfs blkid lsblk findmnt mountpoint \
             bootctl efibootmgr; do
        command -v "$c" >/dev/null 2>&1 || {
            error "Falta el comando «$c». ¿Estás en el ISO de Arch Linux?"
            exit 1
        }
    done
    ok "Herramientas de instalación disponibles."
}

# Llena DISCOS con los discos completos (sin zram) y los muestra numerados.
listar_discos() {
    local nombre n=0
    mapfile -t DISCOS < <(lsblk -dpnro NAME,TYPE 2>/dev/null | awk '$2 == "disk" && $1 !~ /zram/ { print $1 }')
    printf '\n'
    for nombre in "${DISCOS[@]}"; do
        n=$((n + 1))
        printf '  %s%2s%s  %-16s %s\n' "$C_AZUL" "$n" "$C_RESET" "$nombre" "$(lsblk -dno SIZE,MODEL,TRAN "$nombre" 2>/dev/null | xargs)"
    done
    printf '\n'
}

# 0 si el dispositivo $2 es $1 o cuelga de él (partición, LUKS, LVM, RAID…).
# Recorre todos los ancestros con «lsblk -s», así también reconoce un sistema de
# archivos creado sobre el disco entero (sin tabla de particiones).
dispositivo_esta_en_disco() {
    local disco=$1 dispositivo=$2 ancestro
    [ -n "$disco" ] && [ -n "$dispositivo" ] || return 1
    while read -r ancestro; do
        [ "$ancestro" = "$disco" ] && return 0
    done < <(lsblk -nspl -o NAME "$dispositivo" 2>/dev/null)
    return 1
}

# 0 si $1 es el disco del que arrancó el ISO de Arch (/run/archiso/bootmnt).
disco_del_iso() {
    local objetivo=$1 fuente
    fuente=$(findmnt -no SOURCE /run/archiso/bootmnt 2>/dev/null || true)
    [ -n "$fuente" ] || return 1
    dispositivo_esta_en_disco "$objetivo" "$fuente"
}

# 0 si $1 contiene la raíz del sistema que se está ejecutando (protege a quien
# lanza el instalador por error desde un Arch ya instalado).
disco_de_la_raiz_actual() {
    local objetivo=$1 fuente
    fuente=$(findmnt -no SOURCE / 2>/dev/null || true)
    [ -n "$fuente" ] || return 1
    # btrfs añade el subvolumen al nombre: /dev/nvme0n1p2[/@] → /dev/nvme0n1p2
    fuente=${fuente%%\[*}
    [ -b "$fuente" ] || return 1
    dispositivo_esta_en_disco "$objetivo" "$fuente"
}

# Puntos de montaje activos de cualquier partición del disco (uno por línea).
montajes_del_disco() {
    lsblk -no MOUNTPOINTS "$1" 2>/dev/null | sed '/^[[:space:]]*$/d'
}

# Tamaño del disco en bytes (vacío si no se puede leer).
tamano_disco() {
    lsblk -bdno SIZE "$1" 2>/dev/null | head -n1 || true
}

# 0 si se puede instalar en $1 (bloque, disco completo, ni el ISO ni el sistema en uso, tamaño suficiente).
disco_valido() {
    local disco=$1 tipo montajes tam minimo=$((20 * 1024 * 1024 * 1024))
    if [ -z "$disco" ]; then aviso "Escribe el número o la ruta de un disco."; return 1; fi
    if [ ! -b "$disco" ]; then aviso "«$disco» no es un dispositivo de bloque."; return 1; fi
    tipo=$(lsblk -dno TYPE "$disco" 2>/dev/null || true)
    if [ "$tipo" != "disk" ]; then aviso "«$disco» no es un disco completo (tipo: ${tipo:-desconocido})."; return 1; fi
    if disco_del_iso "$disco"; then
        aviso "«$disco» es el medio desde el que arrancaste el ISO; borrarlo detendría la instalación."
        return 1
    fi
    if disco_de_la_raiz_actual "$disco"; then
        error "«$disco» contiene el sistema que estás ejecutando ahora mismo."
        error "No se puede instalar encima del disco en uso. Arranca el ISO de Arch y repite."
        return 1
    fi

    montajes=$(montajes_del_disco "$disco" | tr '\n' ' ' || true)
    if [ -n "$montajes" ]; then
        aviso "Hay particiones de «$disco» montadas: $montajes"
        aviso "Desmóntalas antes de continuar; si no, el instalador se detendrá para no corromper datos."
    fi

    tam=$(tamano_disco "$disco")
    if [ -n "$tam" ] && [ "$tam" -lt "$minimo" ]; then
        aviso "El disco es menor de 20 GiB ($(numfmt --to=iec "$tam" 2>/dev/null || printf '%s bytes' "$tam"))."
        preguntar_si "¿Continuar con un disco tan pequeño?" n || return 1
    fi
}

seleccionar_disco() {
    local disco
    if [ "${INK_YES:-0}" = 1 ]; then
        disco=${INK_DISK:-}
        if [ -z "$disco" ] || [ "${INK_CONFIRMAR_BORRADO:-}" != "$disco" ]; then
            error "Modo desatendido: define INK_DISK y repite la misma ruta en INK_CONFIRMAR_BORRADO."
            exit 1
        fi
        disco_valido "$disco" || exit 1
        DISCO=$disco
        return 0
    fi

    listar_discos
    while :; do
        read -r -p "Disco donde instalar (número o ruta): " disco || { info "Cancelado. No se ha tocado nada."; exit 0; }
        if [[ "$disco" =~ ^[1-9][0-9]?$ ]]; then disco=${DISCOS[disco - 1]:-}; fi
        disco_valido "$disco" || continue

        printf '\n%sVas a borrar TODO el contenido de:%s\n' "$C_ROJO" "$C_RESET"
        lsblk -o NAME,SIZE,TYPE,FSTYPE,MOUNTPOINTS,MODEL "$disco" 2>/dev/null || true
        printf '\n'
        if confirmar_palabra "BORRAR" "Esta acción es irreversible."; then
            # shellcheck disable=SC2034  # la usa el instalador después de elegir el disco
            DISCO=$disco
            return 0
        fi
        aviso "Cancelado. Elige otro disco o vuelve a intentarlo."
    done
}

# GPUs presentes según los ids de fabricante de lspci (10de NVIDIA, 8086 Intel, 1002 AMD).
# Imprime los tipos unidos por «+», p. ej. «intel», «nvidia» o «intel+nvidia» (portátil híbrido).
detectar_gpu() {
    local gpu tipos=()
    gpu=$(lspci -nn 2>/dev/null | grep -Ei 'vga|3d|display' || true)
    [[ "$gpu" == *"[8086:"* ]] && tipos+=(intel)
    [[ "$gpu" == *"[1002:"* ]] && tipos+=(amd)
    [[ "$gpu" == *"[10de:"* ]] && tipos+=(nvidia)
    if [ "${#tipos[@]}" -eq 0 ]; then
        echo otro
    else
        local IFS=+
        echo "${tipos[*]}"
    fi
}

detectar_microcodigo() {
    if grep -q 'GenuineIntel' /proc/cpuinfo 2>/dev/null; then echo intel-ucode
    elif grep -q 'AuthenticAMD' /proc/cpuinfo 2>/dev/null; then echo amd-ucode
    else echo ""; fi
}

elegir_gpu() {
    local detectada eleccion defecto=4 hibrida=""
    detectada=$(detectar_gpu)
    case "$detectada" in
        intel)  info "GPU detectada: Intel.";  defecto=1 ;;
        amd)    info "GPU detectada: AMD.";    defecto=2 ;;
        nvidia) info "GPU detectada: NVIDIA."; defecto=3 ;;
        *+*)    hibrida=$detectada; defecto=5
                info "GPU híbrida detectada: ${detectada//+/ + }." ;;
        *)      info "No pude identificar la GPU." ;;
    esac
    msg "  1) Intel   (mesa + vulkan-intel + intel-media-driver)"
    msg "  2) AMD     (mesa + vulkan-radeon)"
    msg "  3) NVIDIA  (nvidia-open + nvidia-utils)"
    msg "  4) Otra / no instalar drivers específicos"
    [ -n "$hibrida" ] && msg "  5) Híbrida: ${hibrida//+/ + } (instala los drivers de las dos)"
    while :; do
        eleccion=$(preguntar "Elige los drivers de vídeo" "$defecto")
        case "$eleccion" in
            1) GPU=intel; return 0 ;;
            2) GPU=amd; return 0 ;;
            3) GPU=nvidia; return 0 ;;
            4) GPU=none; return 0 ;;
            5) if [ -n "$hibrida" ]; then GPU=$hibrida; return 0; fi
               aviso "Elige 1, 2, 3 o 4." ;;
            *) aviso "Elige una de las opciones de la lista." ;;
        esac
    done
}

# Kernel en uso: $KERNEL en la instalación completa; en un Arch existente, el que esté corriendo.
kernel_activo() {
    if [ -n "${KERNEL:-}" ]; then printf '%s' "$KERNEL"; return 0; fi
    case "$(uname -r)" in
        *-lts) printf 'linux-lts' ;;
        *-zen*) printf 'linux-zen' ;;
        *) printf 'linux' ;;
    esac
}

# Paquetes de vídeo: GPU puede ser un tipo o una combinación («intel+nvidia»).
paquetes_gpu() {
    local tipo
    local IFS=+
    for tipo in ${GPU:-none}; do
        case "$tipo" in
            intel)  printf '%s\n' intel-media-driver intel-media-sdk vulkan-intel lib32-vulkan-intel libva-intel-driver ;;
            amd)    printf '%s\n' vulkan-radeon lib32-vulkan-radeon ;;
            nvidia)
                # nvidia-open solo sirve para el kernel «linux»; lts y zen necesitan su variante.
                case "$(kernel_activo)" in
                    linux-lts) printf '%s\n' nvidia-open-lts nvidia-utils lib32-nvidia-utils ;;
                    linux-zen) printf '%s\n' nvidia-open-dkms dkms linux-zen-headers nvidia-utils lib32-nvidia-utils ;;
                    *)         printf '%s\n' nvidia-open nvidia-utils lib32-nvidia-utils ;;
                esac ;;
        esac
    done
}

nombre_gpu() {
    local tipo nombres=()
    local IFS=+
    for tipo in ${GPU:-none}; do
        case "$tipo" in
            intel)  nombres+=("Intel") ;;
            amd)    nombres+=("AMD") ;;
            nvidia) nombres+=("NVIDIA (nvidia-open)") ;;
        esac
    done
    if [ "${#nombres[@]}" -eq 0 ]; then
        echo "sin drivers específicos"
    else
        IFS=' ' ; local salida=${nombres[0]} n
        for n in "${nombres[@]:1}"; do salida+=" + $n"; done
        echo "$salida"
    fi
}

requerir_usuario_normal() {
    if [ "${EUID:-$(id -u)}" -eq 0 ]; then
        error "Este modo está pensado para ejecutarse como tu usuario normal, no como root."
        error "Si necesitas root, el script pedirá sudo cuando haga falta."
        exit 1
    fi
}

# ¿Estamos en el ISO de Arch Linux (antes de instalar en el disco)?
en_iso_arch() {
    [ -d /run/archiso ] || [ -n "${archiso_http_srv:-}" ]
}

# Mensaje uniforme cuando hace falta un ayudante de AUR y no hay uno utilizable.
# En el ISO no se instala AUR: se pide volver a ejecutar ya en el escritorio normal.
#   aur_desde_escritorio [comando-a-repetir]
aur_desde_escritorio() {
    local cmd=${1:-./install.sh --packages-only}
    if en_iso_arch; then
        aviso "No hay gestor de AUR (paru/yay) disponible en el ISO de Arch."
        aviso "Termina la instalación, reinicia y, ya en el escritorio normal, vuelve a ejecutar:"
        aviso "    $cmd"
    else
        aviso "No hay gestor de AUR (paru/yay). Instálalo y vuelve a ejecutar: $cmd"
    fi
}

# Ejecuta un comando como el usuario indicado, conservando HOME.
# Si ya somos ese usuario (modo --dotfiles-only), se ejecuta directamente.
como_usuario() {
    local usuario=$1 home=$2
    shift 2
    if [ "$(id -un)" = "$usuario" ]; then
        env HOME="$home" USER="$usuario" LOGNAME="$usuario" "$@"
    else
        runuser -u "$usuario" -- env HOME="$home" USER="$usuario" LOGNAME="$usuario" "$@"
    fi
}


# aur_helper → imprime paru o yay si existe y arranca de verdad
aur_helper() {
  local h
  for h in paru yay; do
    if command -v "$h" >/dev/null 2>&1 && "$h" --version >/dev/null 2>&1; then echo "$h"; return 0; fi
  done
  return 1
}

# requerir_aur [script-a-repetir]
requerir_aur() {
  local script=${1:-$0}
  aur_helper >/dev/null 2>&1 && return 0
  if en_iso_arch; then
    printf '\033[33m[!]\033[0m No hay gestor de AUR (paru/yay) en el ISO de Arch.\n' >&2
    printf '    Cuando reinicies y entres al escritorio normal, vuelve a ejecutar: %s\n' "$script" >&2
  else
    printf '\033[33m[!]\033[0m No hay gestor de AUR (paru/yay). Instálalo y vuelve a ejecutar: %s\n' "$script" >&2
  fi
  return 1
}

# confirm "pregunta" s|n → 0 si la respuesta es sí. INK_YES=1 acepta el valor por defecto sin preguntar.
confirm() {
  local def=${2:-s} hint="[S/n]" r
  [ "$def" = n ] && hint="[s/N]"
  if [ "${INK_YES:-0}" = 1 ]; then [ "$def" = s ]; return; fi
  read -rp "$1 $hint " r || r=$def
  r=${r:-$def}
  [[ $r =~ ^[sSyY]$ ]]
}

# keep_pkgs → paquetes intocables
keep_pkgs() {
  printf '%s\n' cups libcups noto-fonts-cjk yt-dlp
  pacman -Qqe 2>/dev/null | grep -E '^lib32-|^wine$|^wine-|^winetricks$|^gamemode$|^gamescope$|^game-devices-udev$|^steam-devices$' || true
}
