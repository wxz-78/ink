# shellcheck shell=bash
# lib/asistente.sh — asistente rápido de la instalación completa.
# Pide solo disco y cuenta; el resto sale con valores por defecto que se revisan y cambian antes de instalar.
# Modo desatendido (INK_YES=1): todo sale de variables INK_*; para borrar hace falta
# INK_DISK y repetirlo en INK_CONFIRMAR_BORRADO.
# Usa las funciones pedir_* de install.sh.

# elegir VARIABLE "título" "valor|descripción"…   (Enter = valor actual)
elegir() {
    local var=$1 titulo_op=$2 n=0 def=1 r op
    shift 2
    msg "$titulo_op:"
    for op in "$@"; do
        n=$((n + 1))
        if [ "${op%%|*}" = "${!var}" ]; then def=$n; fi
        printf '  %s) %s\n' "$n" "${op#*|}"
    done
    while :; do
        r=$(preguntar "Elige" "$def")
        if [[ "$r" =~ ^[1-9]$ ]] && [ "$r" -le "$n" ]; then
            op=${!r}
            printf -v "$var" '%s' "${op%%|*}"
            return 0
        fi
        aviso "Elige un número del 1 al $n."
    done
}

# validar_opcion NOMBRE valor permitido…
validar_opcion() {
    local nombre=$1 valor=$2 p
    shift 2
    for p in "$@"; do
        if [ "$p" = "$valor" ]; then return 0; fi
    done
    error "$nombre no válido: «$valor» (opciones: $*)"
    return 1
}

# Respuestas del último intento, para no repetirlas si algo falla. Nunca contraseñas.
RESPUESTAS=${INK_RESPUESTAS:-/tmp/ink-respuestas}
CAMPOS="FS KERNEL BOOTLOADER GPU NOSMT LUKS USUARIO HOSTNAME ZONA LOCALE KEYMAP XKBLAYOUT XKBVARIANT"

guardar_respuestas() {
    local v
    for v in $CAMPOS; do printf '%s=%s\n' "$v" "${!v}"; done > "$RESPUESTAS" \
        || aviso "No pude guardar las respuestas; si reintentas habrá que repetirlas."
}

# Lee el archivo como datos (nunca con source) y solo acepta los campos conocidos.
recuperar_respuestas() {
    local clave valor
    [ -f "$RESPUESTAS" ] || return 0
    while IFS='=' read -r clave valor; do
        case " $CAMPOS " in
            *" $clave "*) printf -v "$clave" '%s' "$valor" ;;
        esac
    done < "$RESPUESTAS"
    info "Recuperé las respuestas del intento anterior (bórralas con: rm $RESPUESTAS)."
}

# Última red antes de tocar el disco: un dato sin definir detiene todo aquí y no a media instalación.
comprobar_variables() {
    local v
    for v in DISCO CLAVE_USUARIO CLAVE_ROOT LUKS_PASSPHRASE LUKS_UUID MICROCODIGO $CAMPOS; do
        if [ -z "${!v+x}" ]; then
            error "Error interno: falta el dato $v. No se ha tocado el disco."
            exit 1
        fi
    done
}

cargar_valores() {
    MICROCODIGO=$(detectar_microcodigo)
    local gpu
    gpu=$(detectar_gpu)
    if [ "$gpu" = otro ]; then gpu=none; fi

    FS=${INK_FS:-btrfs}
    KERNEL=${INK_KERNEL:-linux}
    BOOTLOADER=${INK_BOOTLOADER:-systemd-boot}
    GPU=${INK_GPU:-$gpu}
    NOSMT=${INK_NOSMT:-1}
    LUKS=${INK_LUKS:-0}
    LUKS_PASSPHRASE=${INK_LUKS_PASSPHRASE:-}
    LUKS_UUID=""
    USUARIO=${INK_USER:-wxz78}
    # bash define HOSTNAME por su cuenta (el del ISO): hay que pisarlo siempre
    HOSTNAME=${INK_HOSTNAME:-xyz-90}
    ZONA=${INK_TIMEZONE:-America/Bogota}
    LOCALE=${INK_LOCALE:-es_CO.UTF-8}
    KEYMAP=${INK_KEYMAP:-la-latin1}
    XKBLAYOUT=${INK_XKBLAYOUT:-latam}
    XKBVARIANT=${INK_XKBVARIANT-deadtilde}

    if [ "${INK_YES:-0}" != 1 ]; then
        recuperar_respuestas
        FS=${INK_FS:-$FS} KERNEL=${INK_KERNEL:-$KERNEL} BOOTLOADER=${INK_BOOTLOADER:-$BOOTLOADER}
        GPU=${INK_GPU:-$GPU} NOSMT=${INK_NOSMT:-$NOSMT} LUKS=${INK_LUKS:-$LUKS}
        USUARIO=${INK_USER:-$USUARIO} HOSTNAME=${INK_HOSTNAME:-$HOSTNAME}
        ZONA=${INK_TIMEZONE:-$ZONA} LOCALE=${INK_LOCALE:-$LOCALE}
        KEYMAP=${INK_KEYMAP:-$KEYMAP} XKBLAYOUT=${INK_XKBLAYOUT:-$XKBLAYOUT}
        XKBVARIANT=${INK_XKBVARIANT-$XKBVARIANT}
    fi

    validar_opcion INK_FS "$FS" btrfs ext4
    validar_opcion INK_KERNEL "$KERNEL" linux linux-lts linux-zen
    validar_opcion INK_BOOTLOADER "$BOOTLOADER" systemd-boot grub limine
    validar_opcion INK_GPU "$GPU" intel amd nvidia none intel+nvidia amd+nvidia intel+amd intel+amd+nvidia
    validar_opcion INK_NOSMT "$NOSMT" 0 1
    validar_opcion INK_LUKS "$LUKS" 0 1
}

pedir_contrasenas() {
    CLAVE_USUARIO=$(pedir_clave "Contraseña para $USUARIO")
    CLAVE_ROOT=$(pedir_clave "Contraseña de root" "$CLAVE_USUARIO")
}

cambiar_teclado() {
    if preguntar_si "¿Teclado latinoamericano (la-latin1 / latam / deadtilde)?" s; then
        KEYMAP=la-latin1 XKBLAYOUT=latam XKBVARIANT=deadtilde
    else
        KEYMAP=$(pedir_keymap)
        XKBLAYOUT=$(pedir_xkblayout)
        XKBVARIANT=$(pedir_xkbvariant)
    fi
}

cambiar_cifrado() {
    LUKS=0 LUKS_PASSPHRASE=""
    if preguntar_si "¿Cifrar el disco con LUKS2? (protege los datos si roban el equipo)" n; then
        LUKS=1
        LUKS_PASSPHRASE=$(pedir_clave "Passphrase de LUKS (se pide al arrancar)")
    fi
}

_fila() { printf '  %s%2s%s  %-14s %s\n' "$C_AZUL" "$1" "$C_RESET" "$2" "$3"; }

resumen_completo() {
    local smt="activo" luks="sin cifrar"
    if [ "$NOSMT" = 1 ]; then smt="desactivado (más seguro, menos rendimiento multihilo)"; fi
    if [ "$LUKS" = 1 ]; then luks="LUKS2"; fi
    linea
    _fila 1  "Disco"      "${C_ROJO}$DISCO ($(lsblk -dno SIZE "$DISCO" 2>/dev/null || printf '?')) · se borrará entero${C_RESET}"
    _fila 2  "Sistema"    "$FS"
    _fila 3  "Kernel"     "$KERNEL"
    _fila 4  "Arranque"   "$BOOTLOADER"
    _fila 5  "GPU"        "$(nombre_gpu)"
    _fila 6  "SMT"        "$smt"
    _fila 7  "Cifrado"    "$luks"
    _fila 8  "Usuario"    "$USUARIO (fish, sudo por wheel)"
    _fila 9  "Equipo"     "$HOSTNAME"
    _fila 10 "Claves"     "definidas"
    _fila 11 "Zona"       "$ZONA"
    _fila 12 "Idioma"     "$LOCALE"
    _fila 13 "Teclado"    "$KEYMAP · $XKBLAYOUT${XKBVARIANT:+ · $XKBVARIANT}"
    linea
}

editar_valor() {
    local smt_op
    case "$1" in
        1)  seleccionar_disco ;;
        2)  elegir FS "Sistema de archivos" "btrfs|btrfs con subvolúmenes y snapshots" "ext4|ext4 simple (sin snapshots)" ;;
        3)  elegir KERNEL "Kernel" "linux|linux (estable)" "linux-lts|linux-lts (soporte largo)" "linux-zen|linux-zen (baja latencia)" ;;
        4)  elegir BOOTLOADER "Gestor de arranque" "systemd-boot|systemd-boot (simple)" "grub|GRUB (el más compatible)" "limine|Limine (ligero)" ;;
        5)  elegir_gpu ;;
        6)  smt_op=$NOSMT
            elegir smt_op "SMT / Hyper-Threading" "1|Desactivado (más seguro, ~20-30 % menos en multihilo)" "0|Activo (más rendimiento)"
            NOSMT=$smt_op ;;
        7)  cambiar_cifrado ;;
        8)  USUARIO=$(pedir_usuario) ;;
        9)  HOSTNAME=$(pedir_hostname) ;;
        10) pedir_contrasenas ;;
        11) ZONA=$(pedir_zona) ;;
        12) LOCALE=$(pedir_locale) ;;
        13) cambiar_teclado ;;
        *)  aviso "No hay opción «$1»." ;;
    esac
}

revisar_y_confirmar() {
    local r
    while :; do
        resumen_completo
        msg "Número = cambiar · INSTALAR = empezar (borra el disco) · salir = cancelar"
        # EOF (Ctrl+D) cancela: nunca se sigue adelante ni se queda en bucle
        read -r -p "> " r || r=salir
        case "$r" in
            INSTALAR)     return 0 ;;
            salir|SALIR)  info "Instalación cancelada. No se ha tocado el disco."; exit 0 ;;
            "")           ;;
            *)            editar_valor "$r" ;;
        esac
    done
}

asistente_instalacion() {
    cargar_valores

    if [ "${INK_YES:-0}" = 1 ]; then
        if [ -z "${INK_PASSWORD:-}" ]; then error "Modo desatendido: falta INK_PASSWORD."; exit 1; fi
        if [ "$LUKS" = 1 ] && [ -z "$LUKS_PASSPHRASE" ]; then error "Modo desatendido: falta INK_LUKS_PASSPHRASE."; exit 1; fi
        CLAVE_USUARIO=$INK_PASSWORD
        CLAVE_ROOT=${INK_ROOT_PASSWORD:-$INK_PASSWORD}
        seleccionar_disco
        resumen_completo
        comprobar_variables
        return 0
    fi

    paso "1/3 · Disco"
    seleccionar_disco

    paso "2/3 · Tu cuenta"
    if [ -z "${INK_USER:-}" ]; then USUARIO=$(pedir_usuario); fi
    if [ -z "${INK_HOSTNAME:-}" ]; then HOSTNAME=$(pedir_hostname); fi
    if [ -n "${INK_PASSWORD:-}" ]; then
        CLAVE_USUARIO=$INK_PASSWORD
        CLAVE_ROOT=${INK_ROOT_PASSWORD:-$INK_PASSWORD}
    else
        pedir_contrasenas
    fi

    # La passphrase no se guarda: si se recuperó LUKS=1 hay que pedirla otra vez
    if [ "$LUKS" = 1 ] && [ -z "$LUKS_PASSPHRASE" ]; then
        LUKS_PASSPHRASE=$(pedir_clave "Passphrase de LUKS (se pide al arrancar)")
    fi

    paso "3/3 · Revisa y ajusta"
    revisar_y_confirmar
    comprobar_variables
    guardar_respuestas
}
