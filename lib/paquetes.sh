# shellcheck shell=bash
# lib/paquetes.sh — listas de paquetes, multilib, paru y AUR.

lista_paquetes() {
    local archivo=$1
    [ -r "$archivo" ] || { error "No encuentro la lista de paquetes: $archivo"; return 1; }
    grep -vE '^[[:space:]]*(#|$)' "$archivo"
}

activar_multilib() {
    local conf=${1:-/etc/pacman.conf}
    [ -r "$conf" ] || { error "No existe $conf"; return 1; }

    # Descomenta el bloque si existe comentado; si no hay ninguno, lo añade.
    sed -i '/^#\[multilib\]/,/^#Include/ s/^#//' "$conf"
    if ! grep -q '^\[multilib\]' "$conf"; then
        printf '\n[multilib]\nInclude = /etc/pacman.d/mirrorlist\n' >> "$conf"
    fi

    sed -i 's/^#Color/Color/' "$conf" 2>/dev/null || true
    sed -i 's/^#ILoveCandy/ILoveCandy/' "$conf" 2>/dev/null || true
    sed -i 's/^#ParallelDownloads.*/ParallelDownloads = 10/' "$conf" 2>/dev/null || true
    grep -q '^ParallelDownloads' "$conf" || sed -i '/^\[options\]/a ParallelDownloads = 10' "$conf"

    ok "Repositorio multilib activado en $conf"
}

instalar_oficiales() {
    local lista_base=${1:-$BASE/packages/base.txt}
    local lista_sistema=${2:-$BASE/packages/sistema.txt}
    local lista_escritorio=${3:-$BASE/packages/escritorio.txt}
    local -a paquetes=()
    local archivo

    for archivo in "$lista_base" "$lista_sistema" "$lista_escritorio"; do
        if [ ! -r "$archivo" ]; then
            error "No encuentro la lista de paquetes: $archivo"
            return 1
        fi
    done

    mapfile -t paquetes < <(
        lista_paquetes "$lista_base"
        lista_paquetes "$lista_sistema"
        lista_paquetes "$lista_escritorio"
        paquetes_gpu
    )

    if [ "${#paquetes[@]}" -eq 0 ]; then
        error "Las listas de paquetes están vacías."
        return 1
    fi

    paso "Actualizando el sistema y el llavero"
    pacman -Sy --noconfirm archlinux-keyring || true
    pacman -Su --noconfirm

    paso "Instalando ${#paquetes[@]} paquetes oficiales"
    # --needed evita reinstalar lo que ya está; --noconfirm acepta los valores por defecto.
    # Si ya hay «wine», wine-staging lo sustituye (los prefijos no se tocan): --ask=4 permite
    # que --noconfirm responda «sí» solo a esa pregunta de conflicto.
    local -a conflicto=()
    if printf '%s\n' "${paquetes[@]}" | grep -qx wine-staging && pacman -Qq wine >/dev/null 2>&1; then
        aviso "Tienes «wine» instalado: se sustituirá por wine-staging."
        conflicto=(--ask=4)
    fi
    pacman -S --needed --noconfirm "${conflicto[@]}" "${paquetes[@]}"
    ok "Paquetes oficiales instalados."
}

paru_funciona() {
    command -v paru >/dev/null 2>&1 && paru --version >/dev/null 2>&1
}

yay_funciona() {
    command -v yay >/dev/null 2>&1 && yay --version >/dev/null 2>&1
}

bootstrap_paru() {
    local usuario=$1 home=$2 build installed_rust=0 rust_ya_estaba=0

    if paru_funciona; then
        ok "paru ya está disponible."
        return 0
    fi

    # paru-bin se enlaza contra una versión concreta de libalpm y deja de arrancar
    # cuando pacman se actualiza («libalpm.so.N»). Se compila paru desde el AUR.
    paso "Compilando paru desde el AUR (tarda unos minutos)"
    pacman -S --needed --noconfirm base-devel git || {
        error "No se pudieron instalar base-devel y git (necesarios para compilar AUR)."
        aur_desde_escritorio "sudo ./install.sh --packages-only   # ya en el escritorio normal"
        return 1
    }
    if ! command -v cargo >/dev/null 2>&1; then
        # rust a mano: así makepkg no pregunta «rust o rustup».
        # Solo se quita después si lo instaló este script; si ya era del usuario, se respeta.
        if pacman -Qq rust >/dev/null 2>&1; then rust_ya_estaba=1; fi
        if pacman -S --needed --noconfirm --asdeps rust; then
            if [ "$rust_ya_estaba" = 0 ]; then installed_rust=1; fi
        else
            error "No se pudo instalar rust (necesario para compilar paru)."
            aur_desde_escritorio "sudo ./install.sh --packages-only   # ya en el escritorio normal"
            return 1
        fi
    fi
    if pacman -Qq paru-bin >/dev/null 2>&1; then
        aviso "paru-bin puede romperse tras actualizar pacman: se reemplaza por paru compilado."
        pacman -Rns --noconfirm paru-bin >/dev/null 2>&1 || true
    fi

    # Antes de borrar nada: HOME debe ser una ruta absoluta que no sea «/» y la
    # carpeta de compilación tiene que colgar de él. Así un HOME vacío o raro no
    # puede convertir el rm -rf en una orden destructiva.
    case "$home" in
        /*) ;;
        *) error "HOME no válido para compilar paru: «$home»"; return 1 ;;
    esac
    if [ "$home" = / ]; then
        error "HOME no puede ser «/» para compilar paru."
        return 1
    fi
    build="$home/.cache/ink-paru-bootstrap"
    case "$build" in
        "$home"/*) ;;
        *) error "Ruta de compilación fuera de $home: $build"; return 1 ;;
    esac
    rm -rf -- "$build"
    mkdir -p "$build"
    chown -R "$usuario:$usuario" "$build"

    # La ruta va como argumento posicional (no interpolada dentro del script):
    # un HOME con comillas, espacios o «$» no puede inyectar órdenes en bash -c.
    if ! como_usuario "$usuario" "$home" bash -c '
        set -Eeuo pipefail
        cd "$1"
        git clone --depth 1 https://aur.archlinux.org/paru.git
        cd paru
        makepkg -si --noconfirm
    ' _ "$build"; then
        error "No se pudo compilar paru."
        aur_desde_escritorio "sudo ./install.sh --packages-only   # ya en el escritorio normal"
        [ "$installed_rust" = 1 ] && pacman -Rns --noconfirm rust >/dev/null 2>&1 || true
        return 1
    fi
    # Rust solo hacía falta para compilar.
    [ "$installed_rust" = 1 ] && pacman -Rns --noconfirm rust >/dev/null 2>&1 || true

    if ! paru_funciona; then
        error "paru se instaló pero no responde."
        return 1
    fi
    ok "paru instalado."
}

instalar_aur() {
    local usuario=$1 home=$2 lista=${3:-$BASE/packages/aur.txt}
    local -a paquetes=()

    mapfile -t paquetes < <(lista_paquetes "$lista")
    if [ "${#paquetes[@]}" -eq 0 ]; then
        info "No hay paquetes de AUR en la lista."
        return 0
    fi

    local helper=""
    if paru_funciona; then
        helper=paru
    elif yay_funciona; then
        helper=yay
    else
        bootstrap_paru "$usuario" "$home" || return 1
        helper=paru
    fi

    paso "Instalando paquetes de AUR con $helper: ${paquetes[*]}"
    # Flags comunes a pacman, paru y yay. Las opciones de yay para responder
    # automáticamente a los PKGBUILD no existen en paru v2: las rechaza y
    # aborta ANTES de descargar, aunque «paru -S paquete» funcione a mano.
    local -a flags=(--needed --noconfirm)
    local -a fallidos=()
    local pkg instalado intento

    # Paquete por paquete: si uno falla (p. ej. un -bin que descarga de GitHub),
    # los demás se instalan igual. Y se reintenta una vez por si fue un fallo
    # puntual de red, el caso más habitual en estos paquetes.
    for pkg in "${paquetes[@]}"; do
        instalado=0
        for intento in 1 2; do
            if como_usuario "$usuario" "$home" "$helper" -S "${flags[@]}" "$pkg"; then
                instalado=1
                break
            fi
            if [ "$intento" -eq 1 ]; then
                aviso "Falló «$pkg» con $helper; se reintenta una vez."
            fi
        done
        [ "$instalado" = 1 ] || fallidos+=("$pkg")
    done

    if [ "${#fallidos[@]}" -gt 0 ]; then
        error "No se pudieron instalar estos paquetes de AUR: ${fallidos[*]}"
        error "Puedes reintentarlos a mano con: $helper -S ${fallidos[*]}"
        return 1
    fi
    ok "Paquetes de AUR instalados."
}

crear_sudo_temporal() {
    local usuario=$1 archivo=/etc/sudoers.d/99-ink-installer tmp
    if [[ ! "$usuario" =~ ^[A-Za-z0-9._-]+$ ]]; then
        error "Nombre de usuario no válido para sudoers: «$usuario»"
        return 1
    fi
    install -d -m 755 /etc/sudoers.d || {
        error "No existe /etc/sudoers.d; no puedo crear la regla temporal."
        return 1
    }

    # Se escribe en un temporal con umask 077, se valida con visudo y solo
    # entonces se publica con mv atómico y modo 440: nunca hay una ventana en
    # la que el archivo sea legible por todos ni esté a medias.
    tmp="/etc/sudoers.d/.99-ink-installer.$$"
    if ! ( umask 077; printf '%s ALL=(ALL:ALL) NOPASSWD: ALL\n' "$usuario" > "$tmp" ); then
        rm -f -- "$tmp"
        error "No pude preparar el sudoers temporal."
        return 1
    fi
    chmod 440 -- "$tmp" || { rm -f -- "$tmp"; error "No pude ajustar los permisos del sudoers temporal."; return 1; }
    if ! visudo -cf "$tmp" >/dev/null 2>&1; then
        rm -f -- "$tmp"
        error "No pude validar el sudoers temporal."
        return 1
    fi
    mv -f -- "$tmp" "$archivo" || { rm -f -- "$tmp"; error "No pude instalar el sudoers temporal."; return 1; }
}

quitar_sudo_temporal() {
    rm -f /etc/sudoers.d/99-ink-installer
}
