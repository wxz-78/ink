#!/usr/bin/env bash
# verificar.sh — comprobación final tras el primer reinicio: confirma que todo lo
# que aplicó el instalador (sistema, servicios, dotfiles, scripts, AUR y Neovim)
# está realmente en su sitio. No necesita root.
#
# Uso:  bash herramientas/verificar.sh
#       ./herramientas/verificar.sh --quiet   (solo fallos)
#
# Sale con código 1 si falta algo imprescindible.

set -uo pipefail
QUIET=0
[ "${1:-}" = --quiet ] && QUIET=1

fallos=0
ok()    { [ "$QUIET" = 1 ] || printf '  \e[32m✔\e[0m %s\n' "$*"; }
bad()   { printf '  \e[31m✘\e[0m %s\n' "$*"; fallos=$((fallos + 1)); }
aviso() { printf '  \e[33m!\e[0m %s\n' "$*"; }
sec()   { printf '\n\e[1m%s\e[0m\n' "$*"; }
hay()   { command -v "$1" >/dev/null 2>&1; }

BASE=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
BIN=$HOME/.local/bin

sec "Arranque y mitigaciones"
if grep -q 'mitigations=' /proc/cmdline; then
    printf '  %s\n' "$(grep -o 'mitigations=[^ ]*' /proc/cmdline)"
else
    printf '  sin «mitigations=» (SMT activo: se eligió así al instalar)\n'
fi
printf '  SMT: %s\n' "$(cat /sys/devices/system/cpu/smt/control 2>/dev/null || echo n/d)"
for f in mds mmio_stale_data vmscape spectre_v2; do
    printf '  %-18s %s\n' "$f:" "$(cat "/sys/devices/system/cpu/vulnerabilities/$f" 2>/dev/null || echo n/d)"
done

sec "Dominio regulatorio Wi-Fi"
iw reg get 2>/dev/null | head -2 || aviso "iw no disponible"
grep -E '^WIRELESS_REGDOM=' /etc/conf.d/wireless-regdom 2>/dev/null || aviso "WIRELESS_REGDOM sin fijar"

sec "Servicios"
for s in NetworkManager bluetooth systemd-resolved systemd-timesyncd earlyoom avahi-daemon \
         ufw tlp ananicy-cpp upower greetd fstrim.timer fwupd-refresh.timer; do
    estado=$(systemctl is-active "$s" 2>&1)
    case $estado in
        active)         ok "$s" ;;
        inactive|failed) aviso "$s: $estado (¿equipo sin ese hardware o servicio opcional?)" ;;
        *)              aviso "$s: $estado" ;;
    esac
done

sec "Configuración del sistema"
for f in /etc/greetd/config.toml /etc/systemd/zram-generator.conf /etc/default/earlyoom \
         /etc/tlp.d/10-ink.conf /etc/udev/rules.d/60-ink-ioschedulers.rules \
         /etc/sysctl.d/99-ink-performance.conf /etc/conf.d/wireless-regdom; do
    [ -e "$f" ] && ok "$f" || aviso "falta $f"
done
[ -e /etc/dconf/db/local.d/00-ink ] && ok "dconf: preferencias GTK" || aviso "falta /etc/dconf/db/local.d/00-ink"
[ -e /etc/snapper/configs/root ] && ok "snapper: configuración de /" || aviso "snapper sin configuración de /"

sec "Librerías y scripts de Ink"
for f in /usr/local/lib/ink/comun.sh /usr/local/lib/ink/hwscan.sh; do
    [ -r "$f" ] && ok "$f" || bad "falta $f (vuelve a ejecutar ./install.sh --dotfiles-only)"
done
faltan_bin=0
for f in "$BIN"/*; do
    [ -f "$f" ] || continue
    [ -x "$f" ] || { bad "no ejecutable: $f"; faltan_bin=1; }
done
[ "$faltan_bin" = 0 ] && ok "scripts de ~/.local/bin ejecutables"

sec "Dotfiles"
for rel in .config/labwc/rc.xml .config/waybar/config.jsonc .config/foot/foot.ini \
           .config/fish/config.fish .config/fuzzel/fuzzel.ini .config/mako/config \
           .config/nvim/init.lua .bashrc .gitconfig; do
    [ -e "$HOME/$rel" ] && ok "$HOME/$rel" || bad "falta $HOME/$rel"
done
for rel in .config/labwc/rc.xml .config/waybar/config.jsonc .config/nvim/init.lua; do
    [ -e "$HOME/$rel" ] && [ -e "$BASE/dotfiles/home/$rel" ] \
        && ! cmp -s "$BASE/dotfiles/home/$rel" "$HOME/$rel" \
        && aviso "$HOME/$rel difiere del repositorio (¿cambios manuales?)"
done
[ -s "$HOME/.local/state/ink/accent" ] && ok "estado de Ink inicializado" || aviso "estado de Ink no inicializado"

sec "Paquetes oficiales y de AUR"
for p in labwc waybar foot fuzzel mako greetd greetd-tuigreet neovim wine-staging winetricks \
         zram-generator earlyoom snapper snap-pac ufw fwupd; do
    pacman -Qq "$p" >/dev/null 2>&1 && ok "$p" || bad "falta el paquete $p"
done
for p in helium-browser-bin piper-tts-bin adwaita-qt6 phinger-cursors wlrctl; do
    if pacman -Qq "$p" >/dev/null 2>&1; then
        ok "AUR: $p"
    else
        aviso "AUR: $p no instalado (si no había red, ejecuta ./install.sh --packages-only)"
    fi
done

sec "Neovim"
if hay nvim; then
    ver=$(nvim --version | head -n1 | sed -E 's/^NVIM v([0-9.]+).*/\1/')
    printf '  versión: %s\n' "$ver"
    if nvim --headless "+if empty(glob('$HOME/.local/share/nvim/lazy/LazyVim')) | cquit 2 | endif" +qa >/dev/null 2>&1; then
        ok "LazyVim instalado"
    else
        aviso "LazyVim aún no está: abre «nvim» una vez con Internet"
    fi
    if nvim --headless "+checkhealth ink" +qa 2>&1 | grep 'ERROR' >/dev/null; then
        bad "«:checkhealth ink» reporta ERROR"
    else
        ok "«:checkhealth ink» sin errores"
    fi
else
    bad "falta nvim"
fi

sec "ink-doctor"
if [ -x "$BIN/ink-doctor" ]; then
    doctor_out=$("$BIN/ink-doctor" 2>&1 || true)
    if grep -qE '[0-9]+ aviso' <<< "$doctor_out"; then
        aviso "ink-doctor reporta avisos: ejecútalo sin redirigir para verlos"
    else
        ok "ink-doctor no encuentra problemas"
    fi
else
    bad "falta ~/.local/bin/ink-doctor"
fi

sec "Errores y avisos del arranque actual"
printf '  prio 3 (errores):    %s\n' "$(journalctl -b -p 3 --no-pager -o cat 2>/dev/null | wc -l)"
printf '  prio 4 (avisos+):    %s\n' "$(journalctl -b -p 4 --no-pager -o cat 2>/dev/null | wc -l)"
journalctl -b -p 4 --no-pager -o short-iso 2>/dev/null | tail -25

echo
if [ "$fallos" = 0 ]; then
    printf '\e[32mVerificación completa: todo en orden.\e[0m\n'
    exit 0
fi
printf '\e[31mVerificación completa: %s fallo(s).\e[0m\n' "$fallos"
exit 1
