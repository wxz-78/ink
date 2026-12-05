# shellcheck shell=bash
# lib/sistema.sh — particionado, montaje, base, chroot, arranque y configuración del sistema.

configurar_particiones() {
    local disco=$DISCO montajes

    paso "Preparando $disco (GPT: ESP de 1 GiB + raíz)"

    if disco_de_la_raiz_actual "$disco"; then
        error "«$disco» contiene el sistema en ejecución; no se toca."
        return 1
    fi

    # Última barrera antes de destruir datos: si /mnt sigue montado o queda
    # cualquier partición del disco montada, se aborta en vez de escribir sobre
    # un sistema de archivos en uso.
    umount -R /mnt 2>/dev/null || true
    if mountpoint -q /mnt; then
        error "/mnt sigue montado. Desmóntalo a mano y vuelve a ejecutar el instalador."
        return 1
    fi
    swapoff -a 2>/dev/null || true
    montajes=$(montajes_del_disco "$disco" | tr '\n' ' ' || true)
    if [ -n "$montajes" ]; then
        error "Hay particiones de «$disco» montadas: $montajes"
        error "Desmóntalas antes de continuar; no se ha borrado nada."
        return 1
    fi

    wipefs -af "$disco"
    sgdisk --zap-all "$disco"
    sgdisk -n 1:0:+1G -t 1:ef00 -c 1:"ESP" "$disco"
    sgdisk -n 2:0:0   -t 2:8300 -c 2:"Arch" "$disco"
    partprobe "$disco" 2>/dev/null || true
    udevadm settle 2>/dev/null || true
    sleep 1

    case "$disco" in
        *[0-9]) PARTICION_ESP="${disco}p1"; PARTICION_RAIZ="${disco}p2" ;;
        *)      PARTICION_ESP="${disco}1";  PARTICION_RAIZ="${disco}2" ;;
    esac

    for _ in $(seq 1 10); do
        [ -b "$PARTICION_ESP" ] && [ -b "$PARTICION_RAIZ" ] && break
        sleep 1
    done
    [ -b "$PARTICION_ESP" ]  || { error "No apareció $PARTICION_ESP"; return 1; }
    [ -b "$PARTICION_RAIZ" ] || { error "No apareció $PARTICION_RAIZ"; return 1; }

    paso "Formateando la ESP y la raíz"
    mkfs.fat -F32 -n ESP "$PARTICION_ESP" >/dev/null

    if [ "$FS" = btrfs ]; then
        mkfs.btrfs -f -L ARCH "$PARTICION_RAIZ" >/dev/null
        mkdir -p /mnt
        mount "$PARTICION_RAIZ" /mnt
        local sv
        for sv in @ @home @root @srv @cache @tmp @log; do
            btrfs subvolume create "/mnt/$sv" >/dev/null
        done
        umount /mnt
    else
        mkfs.ext4 -F -L ARCH "$PARTICION_RAIZ" >/dev/null
    fi

    ROOT_UUID=$(blkid -s UUID -o value "$PARTICION_RAIZ")
    [ -n "$ROOT_UUID" ] || { error "No pude leer el UUID de $PARTICION_RAIZ"; return 1; }
    ok "Particiones creadas. UUID de la raíz: $ROOT_UUID"
}

montar_sistema() {
    paso "Montando el sistema en /mnt"
    mkdir -p /mnt
    if mountpoint -q /mnt; then
        error "/mnt ya está montado. Desmonta antes de continuar."
        return 1
    fi

    if [ "$FS" = btrfs ]; then
        mount -o "subvol=@,noatime,compress=zstd,ssd" "$PARTICION_RAIZ" /mnt
        mkdir -p /mnt/{home,root,srv,var/cache,var/tmp,var/log,boot}
        mount -o "subvol=@home,noatime,compress=zstd,ssd"   "$PARTICION_RAIZ" /mnt/home
        mount -o "subvol=@root,noatime,compress=zstd,ssd"   "$PARTICION_RAIZ" /mnt/root
        mount -o "subvol=@srv,noatime,compress=zstd,ssd"    "$PARTICION_RAIZ" /mnt/srv
        mount -o "subvol=@cache,noatime,compress=zstd,ssd"  "$PARTICION_RAIZ" /mnt/var/cache
        mount -o "subvol=@tmp,noatime,compress=zstd,ssd"    "$PARTICION_RAIZ" /mnt/var/tmp
        mount -o "subvol=@log,noatime,compress=zstd,ssd"    "$PARTICION_RAIZ" /mnt/var/log
    else
        mount "$PARTICION_RAIZ" /mnt
        mkdir -p /mnt/boot
    fi

    mount "$PARTICION_ESP" /mnt/boot
    ok "Sistema montado."
}

instalar_base() {
    local -a paquetes=()

    paso "Instalando la base de Arch Linux (pacstrap)"
    # Un ISO antiguo puede traer llaves caducadas y pacstrap falla con "firma inválida".
    timedatectl set-ntp true >/dev/null 2>&1 || true
    pacman -Sy --noconfirm archlinux-keyring >/dev/null 2>&1 \
        || aviso "No pude refrescar archlinux-keyring en el ISO; sigo igualmente."
    mapfile -t paquetes < <(lista_paquetes "$BASE/packages/base.txt")
    paquetes+=("$KERNEL" "${KERNEL}-headers")
    [ -n "$MICROCODIGO" ] && paquetes+=("$MICROCODIGO")
    case "${BOOTLOADER:-systemd-boot}" in
        grub)   paquetes+=(grub) ;;
        limine) paquetes+=(limine) ;;
    esac

    pacstrap -K /mnt "${paquetes[@]}"
    ok "Base instalada."

    paso "Generando /etc/fstab"
    genfstab -U /mnt > /mnt/etc/fstab
    # La ESP no debe ser legible por todos (bootctl avisa por la semilla aleatoria).
    sed -i -E '/[[:space:]]\/boot[[:space:]]/ s/fmask=[0-9]+,dmask=[0-9]+/umask=0077/' /mnt/etc/fstab
    if ! grep -qE '^tmpfs[[:space:]]+/tmp[[:space:]]' /mnt/etc/fstab; then
        cat >> /mnt/etc/fstab <<'EOF'

# /tmp en RAM (Ink)
tmpfs /tmp tmpfs defaults,noatime,mode=1777 0 0
EOF
    fi
    ok "fstab generado."
}

copiar_instalador() {
    paso "Copiando el instalador dentro del sistema nuevo"
    rm -rf /mnt/root/ink-installer
    cp -a "$BASE" /mnt/root/ink-installer
    ok "Instalador copiado en /root/ink-installer."
}

escribir_env_chroot() {
    local archivo=/mnt/root/ink-installer.env
    {
        printf 'export INK_USUARIO=%q\n'      "$USUARIO"
        printf 'export INK_CLAVE=%q\n'        "$CLAVE_USUARIO"
        printf 'export INK_CLAVE_ROOT=%q\n'   "$CLAVE_ROOT"
        printf 'export INK_HOSTNAME=%q\n'     "$HOSTNAME"
        printf 'export INK_ZONA=%q\n'         "$ZONA"
        printf 'export INK_LOCALE=%q\n'       "$LOCALE"
        printf 'export INK_KEYMAP=%q\n'       "$KEYMAP"
        printf 'export INK_XKBLAYOUT=%q\n'    "$XKBLAYOUT"
        printf 'export INK_XKBVARIANT=%q\n'   "$XKBVARIANT"
        printf 'export INK_DISCO=%q\n'        "$DISCO"
        printf 'export INK_ESP=%q\n'          "$PARTICION_ESP"
        printf 'export INK_RAIZ=%q\n'         "$PARTICION_RAIZ"
        printf 'export INK_ROOT_UUID=%q\n'    "$ROOT_UUID"
        printf 'export INK_FS=%q\n'           "$FS"
        printf 'export INK_KERNEL=%q\n'       "$KERNEL"
        printf 'export INK_BOOTLOADER=%q\n'   "${BOOTLOADER:-systemd-boot}"
        printf 'export INK_GPU=%q\n'          "$GPU"
        printf 'export INK_MICROCODIGO=%q\n'  "$MICROCODIGO"
        printf 'export INK_NOSMT=%q\n'        "${NOSMT:-0}"
        printf 'export INK_RUTA=%q\n'         "/root/ink-installer"
    } > "$archivo"
    chmod 600 "$archivo"
}

ejecutar_chroot() {
    escribir_env_chroot
    paso "Configurando el sistema dentro del chroot (esto tarda un rato)"
    local estado=0
    arch-chroot /mnt /bin/bash -c '
        set -Eeuo pipefail
        set -a
        . /root/ink-installer.env
        set +a
        exec /bin/bash /root/ink-installer/lib/chroot.sh
    ' 2>&1 | tee /mnt/root/ink-install.log || estado=$?
    # Contiene las contraseñas en claro: se borra tanto si salió bien como si falló.
    rm -f /mnt/root/ink-installer.env
    if [ "$estado" -ne 0 ]; then
        error "La configuración dentro del chroot falló."
        error "Registro: /mnt/root/ink-install.log (visible desde el ISO como /mnt/root/ink-install.log)"
        return 1
    fi
    ok "Sistema configurado."
}

desmontar_sistema() {
    sync
    if mountpoint -q /mnt; then
        umount -R /mnt 2>/dev/null || aviso "No pude desmontar todo /mnt; revisa «mount | grep /mnt»."
    fi
}

# ---------------------------------------------------------------------------
# Configuración dentro del sistema (se ejecuta desde chroot.sh o desde el host
# con privilegios, usando / como raíz real).
# ---------------------------------------------------------------------------

_instalar_config() {
    local origen=$1 destino=$2 sello
    [ -r "$origen" ] || { aviso "Falta $origen"; return 0; }
    if [ -e "$destino" ] && ! cmp -s "$origen" "$destino"; then
        sello=$(date +%Y%m%d-%H%M%S)
        cp -a "$destino" "${destino}.ink-bak-$sello"
    fi
    install -Dm644 "$origen" "$destino"
}

aplicar_configs_sistema() {
    local dir=$BASE/system archivo

    paso "Aplicando configuración del sistema"
    [ -r "$dir/greetd.toml" ] && _instalar_config "$dir/greetd.toml" /etc/greetd/config.toml
    [ -r "$dir/zram-generator.conf" ] && _instalar_config "$dir/zram-generator.conf" /etc/systemd/zram-generator.conf
    [ -r "$dir/default/earlyoom" ] && _instalar_config "$dir/default/earlyoom" /etc/default/earlyoom
    [ -r "$dir/tlp.d/10-ink.conf" ] && _instalar_config "$dir/tlp.d/10-ink.conf" /etc/tlp.d/10-ink.conf

    # Preferencias GTK comunes (tema, iconos, fuente y diálogo de archivos) para las apps GTK.
    if [ -r "$dir/dconf.ini" ] && command -v dconf >/dev/null 2>&1; then
        _instalar_config "$dir/dconf.ini" /etc/dconf/db/local.d/00-ink
        dconf update >/dev/null 2>&1 || aviso "dconf update falló; las preferencias GTK se aplicarán al abrir sesión."
    fi

    for archivo in "$dir"/NetworkManager/*.conf; do
        [ -f "$archivo" ] && _instalar_config "$archivo" "/etc/NetworkManager/conf.d/$(basename "$archivo")"
    done
    for archivo in "$dir"/sysctl.d/*.conf; do
        [ -f "$archivo" ] && _instalar_config "$archivo" "/etc/sysctl.d/$(basename "$archivo")"
    done
    for archivo in "$dir"/journald.conf.d/*.conf; do
        [ -f "$archivo" ] && _instalar_config "$archivo" "/etc/systemd/journald.conf.d/$(basename "$archivo")"
    done
    for archivo in "$dir"/logind.conf.d/*.conf; do
        [ -f "$archivo" ] && _instalar_config "$archivo" "/etc/systemd/logind.conf.d/$(basename "$archivo")"
    done
    for archivo in "$dir"/resolved.conf.d/*.conf; do
        [ -f "$archivo" ] && _instalar_config "$archivo" "/etc/systemd/resolved.conf.d/$(basename "$archivo")"
    done
    for archivo in "$dir"/modprobe.d/*.conf; do
        [ -f "$archivo" ] && _instalar_config "$archivo" "/etc/modprobe.d/$(basename "$archivo")"
    done
    for archivo in "$dir"/udev/rules.d/*.rules; do
        [ -f "$archivo" ] && _instalar_config "$archivo" "/etc/udev/rules.d/$(basename "$archivo")"
    done

    # Librerías compartidas del sistema (las usan ink-doctor, ink-hw, ink-clean y los extras).
    # Viven en lib/ para que el instalador y los scripts 2-… 6-… usen exactamente el mismo código.
    for archivo in "$BASE/lib/common.sh" "$BASE/lib/hwscan.sh"; do
        [ -f "$archivo" ] && _instalar_config "$archivo" "/usr/local/lib/ink/$(basename "$archivo")"
    done

    ok "Configuración del sistema aplicada."
}

# País para el dominio regulatorio Wi-Fi, sacado del idioma (es_CO.UTF-8 → CO).
pais_regulatorio() {
    local loc=${LOCALE:-}
    [ -n "$loc" ] || loc=$(sed -n 's/^LANG=//p' /etc/locale.conf 2>/dev/null | head -n1 || true)
    loc=${loc#*_}; loc=${loc%%[.@]*}
    if [[ "$loc" =~ ^[A-Z]{2}$ ]]; then printf '%s' "$loc"; fi
}

# Fija WIRELESS_REGDOM para el helper oficial de wireless-regdb (regla udev).
# Sin esto el kernel queda en el dominio «00» (mundial, el más restrictivo).
configurar_regdom() {
    local conf=/etc/conf.d/wireless-regdom pais
    pais=$(pais_regulatorio)
    if [ -z "$pais" ]; then
        aviso "No pude deducir el país del idioma; dominio Wi-Fi sin fijar (edita $conf)."
        return 0
    fi
    mkdir -p /etc/conf.d
    if grep -qE '^[[:space:]]*WIRELESS_REGDOM=' "$conf" 2>/dev/null; then
        info "Dominio Wi-Fi ya fijado en $conf; no se toca."
        return 0
    fi
    printf '\n# Fijado por el instalador de Ink\nWIRELESS_REGDOM="%s"\n' "$pais" >> "$conf"
    ok "Dominio regulatorio Wi-Fi: $pais"
}

# El usuario «greeter» de greetd se crea con home «/», y el llavero intenta
# escribir en /.local/share/keyrings: se le da un home real.
configurar_greeter() {
    getent passwd greeter >/dev/null 2>&1 || return 0
    install -d -o greeter -g greeter -m 700 /var/lib/greetd
    install -d -o greeter -g greeter -m 700 /var/lib/greetd/.local/share/keyrings
    usermod -d /var/lib/greetd greeter
}

configurar_servicios() {
    local servicio
    paso "Habilitando servicios"

    # greetd será el gestor de sesión: retira otros gestores gráficos si estaban activos.
    # systemd-oomd se desactiva: earlyoom ya cumple esa función y no deben convivir.
    # TLP exige que systemd-rfkill no gestione las radios (TLP las desbloquea al arrancar).
    systemctl mask systemd-rfkill.service systemd-rfkill.socket >/dev/null 2>&1 || true

    for servicio in gdm sddm lightdm ly systemd-oomd; do
        systemctl disable "$servicio" >/dev/null 2>&1 || true
    done

    for servicio in NetworkManager bluetooth systemd-resolved systemd-timesyncd \
                     earlyoom avahi-daemon ufw tlp ananicy-cpp upower \
                     greetd fstrim.timer fwupd-refresh.timer paccache.timer; do
        if ! systemctl enable "$servicio" >/dev/null 2>&1; then
            aviso "No se pudo habilitar $servicio (¿paquete no instalado?)."
        fi
    done

    configurar_greeter
    configurar_regdom
    # bluez crea /var/lib/bluetooth con 700 y su unidad espera 755 (aviso en el journal).
    if [ -d /var/lib/bluetooth ]; then chmod 755 /var/lib/bluetooth; fi

    systemctl set-default graphical.target >/dev/null 2>&1 || true
    if [ "${BOOTLOADER:-systemd-boot}" = systemd-boot ]; then
        systemctl enable systemd-boot-update.service >/dev/null 2>&1 || true
    fi
    systemctl enable snapper-timeline.timer snapper-cleanup.timer >/dev/null 2>&1 || true

    # UFW: política por defecto de escritorio (sin abrir puertos).
    if command -v ufw >/dev/null 2>&1; then
        ufw default deny incoming >/dev/null 2>&1 || true
        ufw default allow outgoing >/dev/null 2>&1 || true
        if ! ufw --force enable >/dev/null 2>&1; then
            # Dentro de un chroot no hay netfilter: se activa para el próximo arranque.
            sed -i 's/^ENABLED=.*/ENABLED=yes/' /etc/ufw/ufw.conf 2>/dev/null || true
        fi
    fi

    # Unidades de usuario que deben arrancar con la sesión (PipeWire, llavero, XDG).
    systemctl --global enable pipewire.socket pipewire-pulse.socket wireplumber.service \
        gnome-keyring-daemon.socket p11-kit-server.socket xdg-user-dirs.service \
        >/dev/null 2>&1 || true

    ok "Servicios configurados."
}

configurar_snapper() {
    command -v snapper >/dev/null 2>&1 || return 0
    [ "$FS" = btrfs ] || return 0

    paso "Configurando snapshots de btrfs (snapper)"
    if [ ! -f /etc/snapper/configs/root ]; then
        # --no-dbus: dentro del chroot no hay demonio D-Bus y sin esto fallaba en silencio.
        snapper --no-dbus -c root create-config / >/dev/null 2>&1 || {
            aviso "No se pudo crear la configuración de snapper; se omite."
            return 0
        }
    fi

    local cfg=/etc/snapper/configs/root
    if [ -r "$cfg" ]; then
        sed -i "s/^ALLOW_USERS=.*/ALLOW_USERS=\"$USUARIO\"/" "$cfg"
        sed -i 's/^NUMBER_LIMIT=.*/NUMBER_LIMIT="8"/' "$cfg"
        sed -i 's/^NUMBER_LIMIT_IMPORTANT=.*/NUMBER_LIMIT_IMPORTANT="4"/' "$cfg"
        sed -i 's/^TIMELINE_CREATE=.*/TIMELINE_CREATE="yes"/' "$cfg"
        sed -i 's/^TIMELINE_CLEANUP=.*/TIMELINE_CLEANUP="yes"/' "$cfg"
        sed -i 's/^TIMELINE_LIMIT_HOURLY=.*/TIMELINE_LIMIT_HOURLY="5"/' "$cfg"
        sed -i 's/^TIMELINE_LIMIT_DAILY=.*/TIMELINE_LIMIT_DAILY="3"/' "$cfg"
        sed -i 's/^TIMELINE_LIMIT_WEEKLY=.*/TIMELINE_LIMIT_WEEKLY="0"/' "$cfg"
        sed -i 's/^TIMELINE_LIMIT_MONTHLY=.*/TIMELINE_LIMIT_MONTHLY="0"/' "$cfg"
        sed -i 's/^TIMELINE_LIMIT_YEARLY=.*/TIMELINE_LIMIT_YEARLY="0"/' "$cfg"
    fi
    systemctl enable snapper-timeline.timer snapper-cleanup.timer >/dev/null 2>&1 || true
    ok "Snapper listo (sin snapshots iniciales)."
}

configurar_systemd_boot() {
    local entrada ucode_img parametros="quiet nowatchdog"
    [ "$FS" = btrfs ] && entrada="rootflags=subvol=@ " || entrada=""
    ucode_img=""
    case "$MICROCODIGO" in
        intel-ucode) ucode_img="/intel-ucode.img" ;;
        amd-ucode)   ucode_img="/amd-ucode.img" ;;
    esac

    # SMT desactivado: cierra MDS/MMIO a costa de rendimiento multihilo (se elige al instalar).
    if [ "${NOSMT:-0}" = 1 ]; then parametros+=" mitigations=auto,nosmt"; fi

    paso "Instalando systemd-boot en la ESP"
    mkdir -p /boot/loader/entries
    if ! bootctl --esp-path=/boot install >/dev/null 2>&1; then
        aviso "bootctl no pudo crear la entrada UEFI; instalo los archivos sin variables."
        bootctl --esp-path=/boot --no-variables install >/dev/null 2>&1 || {
            error "No se pudo instalar systemd-boot."
            return 1
        }
        efibootmgr -c -d "$DISCO" -p 1 -L "Arch Linux" \
            -l '\EFI\systemd\systemd-bootx64.efi' >/dev/null 2>&1 || \
            aviso "No pude crear la entrada con efibootmgr; revísala con «efibootmgr -v»."
    fi

    cat > /boot/loader/loader.conf <<'EOF'
default arch.conf
timeout 4
console-mode max
editor no
EOF

    cat > /boot/loader/entries/arch.conf <<EOF
title   Arch Linux (Ink)
linux   /vmlinuz-${KERNEL}
EOF
    [ -n "$ucode_img" ] && printf 'initrd  %s\n' "$ucode_img" >> /boot/loader/entries/arch.conf
    cat >> /boot/loader/entries/arch.conf <<EOF
initrd  /initramfs-${KERNEL}.img
options ${entrada}root=UUID=${ROOT_UUID} rw ${parametros}
EOF

    cat > /boot/loader/entries/arch-fallback.conf <<EOF
title   Arch Linux (Ink, fallback)
linux   /vmlinuz-${KERNEL}
EOF
    [ -n "$ucode_img" ] && printf 'initrd  %s\n' "$ucode_img" >> /boot/loader/entries/arch-fallback.conf
    cat >> /boot/loader/entries/arch-fallback.conf <<EOF
initrd  /initramfs-${KERNEL}-fallback.img
options ${entrada}root=UUID=${ROOT_UUID} rw ${parametros}
EOF

    if command -v bootctl >/dev/null 2>&1; then
        bootctl --esp-path=/boot set-default arch.conf >/dev/null 2>&1 || true
    fi
    ok "systemd-boot instalado (entradas arch.conf y arch-fallback.conf)."
}

# Parámetros comunes del kernel para los tres gestores (btrfs, SMT).
cmdline_kernel() {
    local c="quiet nowatchdog"
    [ "$FS" = btrfs ] && c="rootflags=subvol=@ $c"
    [ "${NOSMT:-0}" = 1 ] && c+=" mitigations=auto,nosmt"
    printf '%s' "$c"
}

configurar_grub() {
    local c; c=$(cmdline_kernel)
    paso "Instalando GRUB en la ESP"
    sed -i -E "s|^GRUB_CMDLINE_LINUX_DEFAULT=.*|GRUB_CMDLINE_LINUX_DEFAULT=\"$c\"|; s|^GRUB_TIMEOUT=.*|GRUB_TIMEOUT=4|" /etc/default/grub
    if ! grub-install --target=x86_64-efi --efi-directory=/boot --bootloader-id=Arch >/dev/null 2>&1; then
        aviso "grub-install no pudo crear la entrada UEFI; instalo en la ruta de respaldo (EFI/BOOT)."
        grub-install --target=x86_64-efi --efi-directory=/boot --removable >/dev/null 2>&1 || {
            error "No se pudo instalar GRUB."
            return 1
        }
    fi
    grub-mkconfig -o /boot/grub/grub.cfg >/dev/null 2>&1 || { error "grub-mkconfig falló."; return 1; }
    ok "GRUB instalado (el microcódigo lo detecta grub-mkconfig)."
}

configurar_limine() {
    local c ucode_mod="" suf nombre
    c=$(cmdline_kernel)
    case "$MICROCODIGO" in
        intel-ucode|amd-ucode) ucode_mod="    module_path: boot():/${MICROCODIGO}.img" ;;
    esac

    paso "Instalando Limine en la ESP"
    install -Dm644 /usr/share/limine/BOOTX64.EFI /boot/EFI/limine/BOOTX64.EFI
    install -Dm644 /usr/share/limine/BOOTX64.EFI /boot/EFI/BOOT/BOOTX64.EFI   # respaldo por si no hay NVRAM
    efibootmgr -c -d "$DISCO" -p 1 -L "Arch Linux (Limine)" -l '\EFI\limine\BOOTX64.EFI' >/dev/null 2>&1 || \
        aviso "No pude crear la entrada con efibootmgr; arrancará por EFI/BOOT. Revísala con «efibootmgr -v»."

    {
        printf 'timeout: 4\n'
        for suf in "" "-fallback"; do
            nombre="Arch Linux (Ink${suf:+, fallback})"
            printf '\n/%s\n    protocol: linux\n    path: boot():/vmlinuz-%s\n    cmdline: root=UUID=%s rw %s\n' \
                "$nombre" "$KERNEL" "$ROOT_UUID" "$c"
            [ -n "$ucode_mod" ] && printf '%s\n' "$ucode_mod"
            printf '    module_path: boot():/initramfs-%s%s.img\n' "$KERNEL" "$suf"
        done
    } > /boot/limine.conf

    # Al actualizar el paquete, copia el binario nuevo a la ESP.
    install -d /etc/pacman.d/hooks
    cat > /etc/pacman.d/hooks/limine-esp.hook <<'EOF'
[Trigger]
Operation = Install
Operation = Upgrade
Type = Package
Target = limine

[Action]
Description = Actualizando Limine en la ESP...
When = PostTransaction
Exec = /bin/sh -c 'install -Dm644 /usr/share/limine/BOOTX64.EFI /boot/EFI/limine/BOOTX64.EFI && install -Dm644 /usr/share/limine/BOOTX64.EFI /boot/EFI/BOOT/BOOTX64.EFI'
EOF
    ok "Limine instalado (/boot/limine.conf, entradas normal y fallback)."
}

configurar_arranque() {
    case "${BOOTLOADER:-systemd-boot}" in
        grub)   configurar_grub ;;
        limine) configurar_limine ;;
        *)      configurar_systemd_boot ;;
    esac
}

configurar_snapper_y_arranque() {
    configurar_snapper
    configurar_arranque
}

crear_usuario() {
    local grupo
    paso "Creando el usuario $USUARIO"

    if ! id "$USUARIO" >/dev/null 2>&1; then
        useradd -m -s /usr/bin/fish "$USUARIO"
    fi

    # `if` en vez de `&&`: con set -e, un grupo inexistente en la última vuelta abortaba el script.
    for grupo in wheel audio video storage lp network rfkill users input power realtime gamemode; do
        if getent group "$grupo" >/dev/null 2>&1; then
            usermod -aG "$grupo" "$USUARIO"
        fi
    done

    printf '%s:%s\n' "$USUARIO" "$CLAVE_USUARIO" | chpasswd
    printf '%s:%s\n' root "$CLAVE_ROOT" | chpasswd

    printf '%%wheel ALL=(ALL:ALL) ALL\n' > /etc/sudoers.d/10-wheel
    chmod 440 /etc/sudoers.d/10-wheel
    visudo -cf /etc/sudoers.d/10-wheel >/dev/null

    chown -R "$USUARIO:" "/home/$USUARIO"
    ok "Usuario $USUARIO creado (shell fish, grupo wheel)."
}

configurar_hora_locale_hostname() {
    paso "Configurando hora, idioma, teclado y hostname"

    ln -sf "/usr/share/zoneinfo/$ZONA" /etc/localtime
    hwclock --systohc >/dev/null 2>&1 || true

    {
        printf 'en_US.UTF-8 UTF-8\n'
        if [ "$LOCALE" != "en_US.UTF-8" ]; then printf '%s UTF-8\n' "$LOCALE"; fi
    } > /etc/locale.gen
    locale-gen >/dev/null

    {
        printf 'LANG=%s\n' "$LOCALE"
        for var in LC_ADDRESS LC_IDENTIFICATION LC_MEASUREMENT LC_MONETARY LC_NAME \
                   LC_NUMERIC LC_PAPER LC_TELEPHONE LC_TIME; do
            printf '%s=%s\n' "$var" "$LOCALE"
        done
    } > /etc/locale.conf

    {
        printf 'KEYMAP=%s\n' "$KEYMAP"
        printf 'XKBLAYOUT=%s\n' "$XKBLAYOUT"
        if [ -n "$XKBVARIANT" ]; then printf 'XKBVARIANT=%s\n' "$XKBVARIANT"; fi
        printf 'XKBMODEL=pc105\n'
    } > /etc/vconsole.conf

    printf '%s\n' "$HOSTNAME" > /etc/hostname
    cat > /etc/hosts <<EOF
# Standard host addresses
127.0.0.1  localhost
::1        localhost ip6-localhost ip6-loopback
ff02::1    ip6-allnodes
ff02::2    ip6-allrouters
# This host address
127.0.1.1  $HOSTNAME
EOF

    ok "Hora ($ZONA), idioma ($LOCALE), teclado ($KEYMAP) y hostname ($HOSTNAME) listos."
}
