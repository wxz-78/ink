#!/usr/bin/env bash
# lib/chroot.sh — se ejecuta DENTRO del sistema nuevo (arch-chroot), como root.
# Recibe la configuración por variables INK_* desde /root/ink-installer.env.
# shellcheck disable=SC2034  # las variables siguientes las usan las librerías cargadas

set -Eeuo pipefail

BASE="${INK_RUTA:-/root/ink-installer}"
# shellcheck source=comun.sh
. "$BASE/lib/comun.sh"
# shellcheck source=paquetes.sh
. "$BASE/lib/paquetes.sh"
# shellcheck source=dotfiles.sh
. "$BASE/lib/dotfiles.sh"
# shellcheck source=sistema.sh
. "$BASE/lib/sistema.sh"

USUARIO=$INK_USUARIO
CLAVE_USUARIO=$INK_CLAVE
CLAVE_ROOT=$INK_CLAVE_ROOT
HOSTNAME=$INK_HOSTNAME
ZONA=$INK_ZONA
LOCALE=$INK_LOCALE
KEYMAP=$INK_KEYMAP
XKBLAYOUT=$INK_XKBLAYOUT
XKBVARIANT=$INK_XKBVARIANT
DISCO=$INK_DISCO
PARTICION_ESP=$INK_ESP
PARTICION_RAIZ=$INK_RAIZ
ROOT_UUID=$INK_ROOT_UUID
FS=$INK_FS
KERNEL=$INK_KERNEL
BOOTLOADER=${INK_BOOTLOADER:-systemd-boot}
GPU=$INK_GPU
MICROCODIGO=$INK_MICROCODIGO
NOSMT=${INK_NOSMT:-0}
LUKS=${INK_LUKS:-0}
LUKS_UUID=${INK_LUKS_UUID:-}

HOME_USUARIO="/home/$USUARIO"

limpiar() {
    quitar_sudo_temporal 2>/dev/null || true
}
trap limpiar EXIT
trap 'error "Falló la configuración en la línea $LINENO. Revisa el mensaje anterior."' ERR

titulo "Configurando Arch Linux + Ink"
info "Usuario: $USUARIO · Hostname: $HOSTNAME · Kernel: $KERNEL · GPU: $(nombre_gpu)"
info "Disco: $DISCO · Raíz: $FS · UUID: $ROOT_UUID"
linea

# 1. Repositorios y paquetes oficiales.
activar_multilib /etc/pacman.conf
systemd-sysusers >/dev/null 2>&1 || true
instalar_oficiales

# 2. Usuario y contraseñas.
crear_usuario

# 3. AUR (paru) con sudo temporal sin contraseña.
crear_sudo_temporal "$USUARIO"
if ! instalar_aur "$USUARIO" "$HOME_USUARIO"; then
    aviso "La instalación de AUR falló. El sistema seguirá siendo usable;"
    aviso "puedes completarla luego con: paru -S --needed $(lista_paquetes "$BASE/packages/aur.txt" | tr '\n' ' ')"
fi
quitar_sudo_temporal

# 4. Hora, idioma, teclado y hostname (antes del initramfs: el hook sd-vconsole lee vconsole.conf).
configurar_hora_locale_hostname

# 5. Initramfs con los hooks de Ink.
paso "Configurando y regenerando el initramfs"
if [ "${INK_LUKS:-0}" = 1 ]; then
cat > /etc/mkinitcpio.conf <<'EOF'
# Configuración de Ink: systemd + microcódigo + consola con teclado latino + LUKS.
MODULES=()
BINARIES=()
FILES=()
HOOKS=(base systemd autodetect microcode modconf kms keyboard sd-vconsole sd-encrypt block filesystems fsck)
EOF
else
cat > /etc/mkinitcpio.conf <<'EOF'
# Configuración de Ink: systemd + microcódigo + consola con teclado latino.
MODULES=()
BINARIES=()
FILES=()
HOOKS=(base systemd autodetect microcode modconf block keyboard sd-vconsole filesystems)
EOF
fi
mkinitcpio -P

# 6. Snapshots y arranque.
configurar_snapper_y_arranque

# 7. Configuración del sistema (zram, DNS, sysctl, greetd, udev, librerías Ink).
aplicar_configs_sistema
configurar_servicios

# 8. Dotfiles, estado de Ink y navegador.
desplegar_dotfiles "$HOME_USUARIO" "$USUARIO"
fijar_teclado_labwc "$HOME_USUARIO" "$XKBLAYOUT" "$XKBVARIANT" || true
configurar_estado_ink "$HOME_USUARIO" "$USUARIO"
fijar_navegador "$HOME_USUARIO" "$USUARIO"
actualizar_caches_usuario "$HOME_USUARIO" "$USUARIO"

# 9. Ajustes finales.
chown -R "$USUARIO:" "$HOME_USUARIO"
systemctl daemon-reload >/dev/null 2>&1 || true

ok "Sistema base, escritorio Ink y dotfiles configurados."
info "Al primer inicio: entra con $USUARIO, abre una terminal y ejecuta «nvim» una vez"
info "para que LazyVim descargue sus plugins (necesita Internet)."
