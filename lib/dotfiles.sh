# shellcheck shell=bash
# lib/dotfiles.sh — despliegue y restauración segura de los dotfiles de Ink.
#
# La usan install.sh, dotfiles.sh y lib/chroot.sh. Así el instalador completo,
# el modo --dotfiles-only y el script independiente se comportan exactamente
# igual: respaldan sin borrar, no escriben a través de enlaces simbólicos y no
# tocan archivos idénticos (conservan sus permisos).
#
# Variables:
#   INK_DRY_RUN=1   muestra lo que haría sin tocar nada
#   INK_YES=1       no pregunta (el teclado se deja como está)

INK_BACKUP_DIR=""
INK_BACKUP_COUNT=0
INK_ENV_NUEVO=0

_ink_hay_algo() {
    [ -e "$1" ] || [ -L "$1" ]
}

_ink_simulacion() {
    [ "${INK_DRY_RUN:-0}" = 1 ]
}

_ink_modo_archivo() {
    if [ -x "$1" ]; then printf '755'; else printf '644'; fi
}

_ink_nuevo_backup() {
    local home=$1
    INK_BACKUP_DIR="$home/.ink-backup-$(date +%Y%m%d-%H%M%S)"
    while _ink_hay_algo "$INK_BACKUP_DIR"; do
        INK_BACKUP_DIR+="+"
    done
}

# Mueve ~/REL a la copia de seguridad. Es un movimiento (no una copia) para que
# el despliegue sea atómico incluso con configuraciones grandes.
_ink_respaldar() {
    local home=$1 rel=$2
    _ink_hay_algo "$home/$rel" || return 0

    if _ink_simulacion; then
        printf 'respaldaría  ~/%s\n' "$rel"
        return 0
    fi

    [ -n "$INK_BACKUP_DIR" ] || _ink_nuevo_backup "$home"
    mkdir -p "$INK_BACKUP_DIR/$(dirname "$rel")"
    mv -- "$home/$rel" "$INK_BACKUP_DIR/$rel"
    INK_BACKUP_COUNT=$((INK_BACKUP_COUNT + 1))
}

# Si algún directorio intermedio de ~/REL es un enlace simbólico, lo respalda y
# crea un directorio real. Así nunca se escribe en el tema original al que
# apuntaba (Colloid, nwg-look, etc.).
_ink_asegurar_padres() {
    local home=$1 rel=$2 dir acc="" p
    local -a partes=()
    dir=$(dirname "$rel")
    [ "$dir" = . ] && return 0
    IFS=/ read -ra partes <<< "$dir"
    for p in "${partes[@]}"; do
        [ -n "$p" ] || continue
        acc="${acc:+$acc/}$p"
        if [ -L "$home/$acc" ]; then
            _ink_respaldar "$home" "$acc"
            _ink_simulacion || mkdir -p "$home/$acc"
        fi
    done
}

_ink_instalar_archivo() {
    local home=$1 rel=$2 origen=$3 modo
    _ink_asegurar_padres "$home" "$rel"

    # Idéntico: no se toca. Solo se recupera el permiso de ejecución si falta.
    if [ -f "$home/$rel" ] && [ ! -L "$home/$rel" ] && cmp -s "$origen" "$home/$rel"; then
        if [ -x "$origen" ] && [ ! -x "$home/$rel" ]; then
            if _ink_simulacion; then
                printf 'daría +x     ~/%s\n' "$rel"
            else
                chmod 755 "$home/$rel"
            fi
        fi
        return 0
    fi

    _ink_respaldar "$home" "$rel"
    if _ink_simulacion; then
        printf 'copiaría     ~/%s\n' "$rel"
        return 0
    fi

    modo=$(_ink_modo_archivo "$origen")
    install -Dm"$modo" "$origen" "$home/$rel"
    if [ "$rel" = ".config/labwc/environment" ]; then
        INK_ENV_NUEVO=1
    fi
}

# Entradas de menú que no aportan nada en el lanzador de Ink.
ocultar_entradas_lanzador() {
    local home=$1 id src dst ocultas=0
    local -a entradas=(
        xfce4-about.desktop thunar-settings.desktop thunar-bulk-rename.desktop
        foot-server.desktop footclient.desktop fish.desktop imv-dir.desktop
        avahi-discover.desktop bssh.desktop bvnc.desktop lstopo.desktop
        org.qt-project.qdbusviewer.desktop org.qt-project.assistant.desktop
        org.qt-project.designer.desktop org.qt-project.linguist.desktop
    )

    for id in "${entradas[@]}"; do
        src="/usr/share/applications/$id"
        dst="$home/.local/share/applications/$id"
        [ -f "$src" ] || continue
        _ink_hay_algo "$dst" && continue
        ocultas=$((ocultas + 1))
        if _ink_simulacion; then
            printf 'ocultaría    %s\n' "$id"
            continue
        fi
        mkdir -p "$home/.local/share/applications"
        awk '/^\[Desktop Entry\]/{print; print "NoDisplay=true"; next} !/^NoDisplay=/' \
            "$src" > "$dst"
    done
    if [ "$ocultas" -gt 0 ] && ! _ink_simulacion; then
        ok "Ocultadas $ocultas entrada(s) del lanzador."
    fi
}

desplegar_dotfiles() {
    local home=$1 usuario=${2:-$(id -un)} origen="${INK_ORIGEN:-$BASE/dotfiles/home}"
    local f rel

    [ -d "$origen" ] || { error "No encuentro $origen"; return 1; }
    [ -d "$home" ] || { error "No existe el directorio personal $home"; return 1; }

    INK_BACKUP_DIR=""
    INK_BACKUP_COUNT=0
    # shellcheck disable=SC2034  # lo consulta dotfiles.sh para preguntar el teclado
    INK_ENV_NUEVO=0

    paso "Copiando dotfiles de Ink en $home"
    # waybar lee config/config.json antes que config.jsonc: un archivo viejo
    # taparía la barra nueva. Se respaldan aunque no formen parte del origen.
    _ink_respaldar "$home" ".config/waybar/config"
    _ink_respaldar "$home" ".config/waybar/config.json"

    while IFS= read -r -d '' f; do
        rel=${f#"$origen"/}
        _ink_instalar_archivo "$home" "$rel" "$f"
    done < <(find "$origen" -type f -print0 | sort -z)

    # La carpeta existe aunque todavía no haya imágenes.
    _ink_simulacion || mkdir -p "$home/.local/share/backgrounds"
    ocultar_entradas_lanzador "$home"

    if [ "$INK_BACKUP_COUNT" -gt 0 ]; then
        ok "Copia de seguridad guardada en $INK_BACKUP_DIR ($INK_BACKUP_COUNT elemento(s))."
    elif [ -n "$INK_BACKUP_DIR" ]; then
        rmdir "$INK_BACKUP_DIR" 2>/dev/null || true
    fi

    if [ "${EUID:-$(id -u)}" -eq 0 ] && [ -n "${2:-}" ]; then
        local -a para_usuario=(
            "$home/.config" "$home/.local" "$home/Voces"
            "$home/.bashrc" "$home/.bash_profile" "$home/.bash_logout"
            "$home/.gitconfig"
        )
        # La copia de seguridad también debe ser del usuario, no de root.
        if [ -d "$INK_BACKUP_DIR" ]; then
            para_usuario+=("$INK_BACKUP_DIR")
        fi
        chown -R "$usuario:" "${para_usuario[@]}" 2>/dev/null || true
    fi

    if _ink_simulacion; then
        info "Simulación: no se ha cambiado nada."
    else
        ok "Dotfiles de Ink desplegados en $home"
    fi
}

ultima_copia_ink() {
    local home=$1
    find "$home" -maxdepth 1 -type d -name '.ink-backup-*' 2>/dev/null | sort | tail -n1
}

# Copias de ~/.ink-backup-* de la más reciente a la más antigua.
listar_copias_ink() {
    local home=$1
    find "$home" -maxdepth 1 -type d -name '.ink-backup-*' 2>/dev/null | sort -r
}

# Cuenta archivos y enlaces de una copia sin abortar el script si find falla.
_ink_contar_archivos() {
    local n
    n=$(find "$1" -mindepth 1 \( -type f -o -type l \) -print 2>/dev/null | wc -l) || n=0
    printf '%s' "${n:-0}"
}

# Muestra cada copia con su número de archivos. Devuelve 1 si no hay ninguna.
mostrar_copias_ink() {
    local home=$1 copia total=0 n
    while IFS= read -r copia; do
        [ -n "$copia" ] || continue
        total=$((total + 1))
        n=$(_ink_contar_archivos "$copia")
        printf '  %s  (%s archivo(s))\n' "${copia##*/}" "$n"
    done < <(listar_copias_ink "$home")

    if [ "$total" -eq 0 ]; then
        info "No hay copias en $home/.ink-backup-*"
        return 1
    fi
    return 0
}

restaurar_dotfiles() {
    local home=$1 copia=${2:-}
    local f rel n=0 archivos copia_abs

    [ -d "$home" ] || { error "No existe el directorio personal $home"; return 1; }
    [ -n "$copia" ] || copia=$(ultima_copia_ink "$home")
    [ -n "$copia" ] && [ -d "$copia" ] \
        || { error "No hay copias en $home/.ink-backup-*: nada que restaurar."; return 1; }
    copia=${copia%/}

    # Normaliza la ruta (admite relativas) y avisa si la copia no está en $HOME.
    copia_abs=$(cd "$copia" 2>/dev/null && pwd) \
        || { error "No puedo entrar en la copia «$copia»."; return 1; }
    copia=$copia_abs
    case "$copia" in
        "$home"/*) ;;
        *) aviso "La copia está fuera de $home; se restaurará ahí de todos modos." ;;
    esac

    # Cambiar el HOME es destructivo aunque se respalde antes: confirma en terminal.
    if [ -t 0 ] && [ "${INK_YES:-0}" != 1 ] && ! _ink_simulacion; then
        archivos=$(_ink_contar_archivos "$copia")
        if ! preguntar_si "¿Restaurar ${copia##*/} ($archivos archivo(s))? Lo actual se respaldará antes" n; then
            info "Restauración cancelada: no se ha cambiado nada."
            return 1
        fi
    fi

    INK_BACKUP_DIR=""
    INK_BACKUP_COUNT=0
    _ink_nuevo_backup "$home"

    paso "Restaurando desde $copia"
    while IFS= read -r -d '' f; do
        rel=${f#"$copia"/}
        # Igual que al desplegar: si un directorio del destino es un enlace
        # simbólico, se respalda y se crea uno real antes de escribir dentro.
        _ink_asegurar_padres "$home" "$rel"
        _ink_respaldar "$home" "$rel"
        n=$((n + 1))
        if _ink_simulacion; then
            printf 'restauraría  ~/%s\n' "$rel"
            continue
        fi
        mkdir -p "$home/$(dirname "$rel")"
        cp -a -- "$f" "$home/$rel"
    done < <(find "$copia" -mindepth 1 \( -type f -o -type l \) -print0 | sort -z)

    if [ "$n" -eq 0 ]; then
        error "La carpeta $copia está vacía."
        return 1
    fi

    if _ink_simulacion; then
        info "Simulación: no se ha cambiado nada."
        return 0
    fi

    if [ "$INK_BACKUP_COUNT" -gt 0 ]; then
        ok "$n elemento(s) restaurados. Lo que había antes quedó en $INK_BACKUP_DIR."
    else
        ok "$n elemento(s) restaurados. No había nada que respaldar."
    fi
}

# Fija en ~/.config/labwc/environment la distribución de teclado de la sesión.
# labwc lee XKB_DEFAULT_*, no /etc/vconsole.conf: sin esto, el teclado elegido
# al instalar solo afectaba a la consola y el escritorio quedaba en latam.
#   fijar_teclado_labwc HOME LAYOUT [VARIANTE]
fijar_teclado_labwc() {
    local home=$1 layout=${2:-} variant=${3:-} env_file="$1/.config/labwc/environment"

    _ink_simulacion && return 0
    [ -f "$env_file" ] || return 0
    if [[ ! "$layout" =~ ^[A-Za-z0-9_.,-]+$ ]] \
       || { [ -n "$variant" ] && [[ ! "$variant" =~ ^[A-Za-z0-9_.,-]+$ ]]; }; then
        aviso "Teclado no válido («$layout» «$variant»): se deja el del archivo de entorno."
        return 1
    fi

    if grep -q '^XKB_DEFAULT_LAYOUT=' "$env_file"; then
        sed -i "s|^XKB_DEFAULT_LAYOUT=.*|XKB_DEFAULT_LAYOUT=$layout|" "$env_file"
    else
        printf 'XKB_DEFAULT_LAYOUT=%s\n' "$layout" >> "$env_file"
    fi
    sed -i '/^XKB_DEFAULT_VARIANT=/d' "$env_file"
    if [ -n "$variant" ]; then
        sed -i "/^XKB_DEFAULT_LAYOUT=/a XKB_DEFAULT_VARIANT=$variant" "$env_file"
    fi
    ok "Teclado del escritorio: $layout${variant:+ ($variant)}"
}

# Pregunta la distribución solo si el archivo de entorno se acaba de instalar
# y hay terminal. Compartida por install.sh --dotfiles-only y dotfiles.sh.
preguntar_teclado_escritorio() {
    local home=$1 env_file="$1/.config/labwc/environment" cur kb layouts

    _ink_simulacion && return 0
    [ "$INK_ENV_NUEVO" = 1 ] && [ -t 0 ] && [ "${INK_YES:-0}" != 1 ] || return 0
    [ -f "$env_file" ] || return 0

    cur=$(sed -n 's/^XKB_DEFAULT_LAYOUT=//p' "$env_file")
    read -rp "Distribución de teclado del escritorio (ej.: latam, es, us, gb, br, fr, de) [${cur:-latam}]: " kb || kb=""
    kb=${kb:-${cur:-latam}}
    [ "$kb" != "$cur" ] || return 0

    layouts=$(localectl list-x11-keymap-layouts 2>/dev/null || true)
    if [[ $kb =~ ^[a-z0-9_]+$ ]] && { [ -z "$layouts" ] || grep -qx -- "$kb" <<<"$layouts"; }; then
        if [ "$kb" = latam ]; then
            fijar_teclado_labwc "$home" latam deadtilde
        else
            fijar_teclado_labwc "$home" "$kb" ""
        fi
    else
        aviso "«$kb» no es una distribución válida: se deja $cur (lista: localectl list-x11-keymap-layouts)."
    fi
}

configurar_estado_ink() {
    local home=$1 estado="$1/.local/state/ink"

    _ink_simulacion && { info "Simulación: no se prepara el estado inicial de Ink."; return 0; }

    mkdir -p "$estado"
    [ -s "$estado/accent" ]     || printf 'tinta\n' > "$estado/accent"
    [ -s "$estado/accent-hex" ] || printf 'fdfdfd\n' > "$estado/accent-hex"
    # Sin fondos incluidos: la sesión arranca con el lienzo cromado liso de swaybg.
    # Si el usuario añade imágenes a ~/.local/share/backgrounds, `wallpaper` las encontrará igualmente.
    [ -s "$estado/mode" ]       || printf 'fill\n' > "$estado/mode"

    if [ "${EUID:-$(id -u)}" -eq 0 ] && [ -n "${2:-}" ]; then
        chown -R "$2:" "$estado"
    fi
    ok "Estado inicial de Ink preparado (tema Ink, lienzo cromado liso)."
}

instalar_libs_ink() {
    local origen="$BASE/lib"
    [ -r "$origen/comun.sh" ] && [ -r "$origen/hwscan.sh" ] \
        || { aviso "No encuentro lib/comun.sh o lib/hwscan.sh; se omiten las librerías compartidas."; return 0; }

    if [ "${EUID:-$(id -u)}" -ne 0 ]; then
        if ! command -v sudo >/dev/null 2>&1; then
            aviso "Se necesitan permisos para copiar /usr/local/lib/ink (instala sudo o hazlo a mano)."
            return 1
        fi
        sudo install -d -m 755 /usr/local/lib/ink
        sudo install -m 644 "$origen/comun.sh" "$origen/hwscan.sh" /usr/local/lib/ink/
    else
        install -d -m 755 /usr/local/lib/ink
        install -m 644 "$origen/comun.sh" "$origen/hwscan.sh" /usr/local/lib/ink/
    fi
    ok "Librerías de Ink instaladas en /usr/local/lib/ink"
}

fijar_navegador() {
    local home=$1 usuario=$2
    local mime="$home/.config/mimeapps.list"

    _ink_simulacion && { info "Simulación: no se fija el navegador predeterminado."; return 0; }

    if [ ! -f /usr/share/applications/helium.desktop ]; then
        aviso "Helium no está instalado; se omite el navegador predeterminado."
        return 0
    fi

    if como_usuario "$usuario" "$home" xdg-settings set default-web-browser helium.desktop >/dev/null 2>&1; then
        ok "Helium configurado como navegador predeterminado."
        return 0
    fi

    # Respaldo manual si xdg-settings no puede hacerlo (por ejemplo, en un chroot).
    if ! grep -q '^x-scheme-handler/http=' "$mime" 2>/dev/null; then
        # No se escribe a través de un enlace simbólico.
        if [ -L "$mime" ]; then
            _ink_respaldar "$home" ".config/mimeapps.list"
        fi
        if grep -q '^\[Default Applications\]' "$mime" 2>/dev/null; then
            sed -i '/^\[Default Applications\]/a x-scheme-handler/http=helium.desktop;\nx-scheme-handler/https=helium.desktop;\ntext/html=helium.desktop;' "$mime"
        else
            printf '\n[Default Applications]\nx-scheme-handler/http=helium.desktop;\nx-scheme-handler/https=helium.desktop;\ntext/html=helium.desktop;\n' >> "$mime"
        fi
    fi
    ok "Navegador predeterminado anotado en mimeapps.list."
}

actualizar_caches_usuario() {
    local home=$1 usuario=$2

    _ink_simulacion && { info "Simulación: no se actualizan las cachés del usuario."; return 0; }

    como_usuario "$usuario" "$home" bash -c '
        command -v xdg-user-dirs-update >/dev/null 2>&1 && xdg-user-dirs-update || true
        command -v update-desktop-database >/dev/null 2>&1 && update-desktop-database "$HOME/.local/share/applications" 2>/dev/null || true
        command -v fc-cache >/dev/null 2>&1 && fc-cache -f >/dev/null 2>&1 || true
    ' || true
    ok "Directorios del usuario y cachés actualizados."
}

# Recarga la sesión de Ink sin cerrarla (waybar, mako y labwc).
recargar_sesion_ink() {
    if [ "${INK_NO_RELOAD:-0}" = 1 ]; then
        info "Sin recargar la sesión (INK_NO_RELOAD=1)."
        return 0
    fi
    if pgrep -x waybar >/dev/null 2>&1; then
        pkill -x waybar 2>/dev/null || true
        sleep 0.5
        setsid -f waybar -c "$HOME/.config/waybar/config.jsonc" \
            -s "$HOME/.config/waybar/style.css" >/dev/null 2>&1 || true
    fi
    if pgrep -x mako >/dev/null 2>&1 && command -v makoctl >/dev/null 2>&1; then
        makoctl reload >/dev/null 2>&1 || true
    fi
    if pgrep -x labwc >/dev/null 2>&1; then
        if labwc --reconfigure; then
            ok "Dotfiles copiados y labwc recargado."
        fi
    else
        msg "Inicia labwc o reinicia la sesión para ver los cambios."
    fi
}
