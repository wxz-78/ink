#!/usr/bin/env bash
# 3-privacy.sh — seguridad y privacidad de sistema.
#   dns        DNS cifrado (DoT) con systemd-resolved + Quad9
#   network    NetworkManager: MAC estable por red en Wi-Fi (Ethernet no se toca), IPv6 privado
#   firewall   ufw: entrante denegado, saliente permitido
#   hardening  sysctl + sin coredumps
# Uso:  ./3-privacy.sh [dns network firewall hardening]   (sin argumentos = todos)
#       ./3-privacy.sh --revert
# Variables:  DOT_MODE=opportunistic  (predeterminado; "yes" = DoT estricto, no cae en portales cautivos)
#             MAC_MODE=stable         (predeterminado; "random" = MAC nueva en cada conexión)
set -euo pipefail

case "${1:-}" in
  -h|--help) sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
esac

# Re-ejecuta como root pasando el modo por argumentos: `sudo -E` no es de fiar,
# sudoers aplica env_reset y descartaría DOT_MODE/MAC_MODE sin avisar.
if [[ $EUID -ne 0 ]]; then
  exec sudo bash "$0" --ink-root "${DOT_MODE:-opportunistic}" "${MAC_MODE:-stable}" "$@"
fi
if [[ "${1:-}" == "--ink-root" ]]; then
  shift
  DOT_MODE="${1:-opportunistic}"
  if [[ $# -gt 0 ]]; then shift; fi
  MAC_MODE="${1:-stable}"
  if [[ $# -gt 0 ]]; then shift; fi
fi
DOT_MODE="${DOT_MODE:-opportunistic}"
MAC_MODE="${MAC_MODE:-stable}"
case "$DOT_MODE" in yes|opportunistic) ;; *) echo "DOT_MODE inválido: $DOT_MODE"; exit 1 ;; esac
case "$MAC_MODE" in stable|random) ;; *) echo "MAC_MODE inválido: $MAC_MODE"; exit 1 ;; esac
ok()   { printf '\e[32m[ok]\e[0m %s\n' "$*"; }
warn() { printf '\e[33m[!]\e[0m %s\n' "$*"; }

mod_dns() {
  install -Dm644 /dev/stdin /etc/systemd/resolved.conf.d/10-privacy.conf <<CONF
[Resolve]
DNS=9.9.9.9#dns.quad9.net 149.112.112.112#dns.quad9.net 2620:fe::fe#dns.quad9.net 2620:fe::9#dns.quad9.net
# FallbackDNS vacío dejaba a resolved sin plan B: sin lista no hay a dónde
# recurrir si los servidores globales fallan (red de hotel, portal cautivo).
# Ojo: en modo oportunista (DOT_MODE=opportunistic) resolved puede caer a DNS en texto plano
# si el servidor no responde por TLS; con DOT_MODE=yes nunca lo hace. Así que el respaldo
# prioriza que haya internet sobre que todo vaya cifrado. Esta es la única fuga posible.
FallbackDNS=1.1.1.1 9.9.9.9
Domains=~.
DNSOverTLS=${DOT_MODE}
DNSSEC=allow-downgrade
LLMNR=no
MulticastDNS=no
CONF
  systemctl enable --now systemd-resolved
  # Guarda la configuración original para que --revert pueda devolverla (cp -a conserva un enlace simbólico).
  if [ ! -e /etc/resolv.conf.ink-bak ] && [ ! -L /etc/resolv.conf.ink-bak ] \
     && { [ -e /etc/resolv.conf ] || [ -L /etc/resolv.conf ]; }; then
    cp -a /etc/resolv.conf /etc/resolv.conf.ink-bak
  fi
  ln -sf /run/systemd/resolve/stub-resolv.conf /etc/resolv.conf
  systemctl restart systemd-resolved
  if systemctl is-active --quiet NetworkManager; then   # NM debe delegar el DNS en resolved, o lo pisa
    install -Dm644 /dev/stdin /etc/NetworkManager/conf.d/10-dns-resolved.conf <<'NMCONF'
[main]
dns=systemd-resolved
NMCONF
    systemctl restart NetworkManager
  fi
  ok "DNS cifrado (DoT: ${DOT_MODE}) · verifica: resolvectl status"
  [[ $DOT_MODE == yes ]] && warn "DoT estricto: en redes con portal cautivo (hotel, café) vuelve a ejecutarlo con DOT_MODE=opportunistic."
  return 0
}

mod_network() {
  if ! systemctl is-active --quiet NetworkManager; then warn "NetworkManager inactivo; omito network."; return 0; fi
  install -Dm644 /dev/stdin /etc/NetworkManager/conf.d/20-privacy.conf <<CONF
[device]
wifi.scan-rand-mac-address=yes

[connection]
wifi.cloned-mac-address=${MAC_MODE}
ipv6.ip6-privacy=2
CONF
  # Ethernet conserva su MAC: la MAC de un cable solo la ve tu switch/router, y cambiarla rompe DHCP con reserva,
  # Wake-on-LAN y redes con control por MAC (universidades, oficinas). Si la quieres: ethernet.cloned-mac-address=stable
  systemctl restart NetworkManager
  ok "MAC ${MAC_MODE} en Wi-Fi + IPv6 privado (Ethernet sin cambios). Reconecta la red para aplicarlo."
}

mod_firewall() {
  command -v ufw >/dev/null || pacman -S --needed --noconfirm ufw
  systemctl enable --now ufw.service
  # Si este equipo ya sirve SSH, se permite su puerto ANTES de cerrar lo entrante: si no, quedarías sin acceso remoto.
  # (`limit` = permitido, pero con freno a los intentos repetidos.) Sin sshd activo no se abre nada.
  if systemctl is-active --quiet sshd.service 2>/dev/null || systemctl is-active --quiet sshd.socket 2>/dev/null; then
    local p ports
    ports=$(ss -tlnpH 2>/dev/null | awk '/"sshd"/ { n = split($4, a, ":"); print a[n] }' | sort -un)
    for p in ${ports:-22}; do
      if ufw limit "${p}/tcp" >/dev/null; then ok "ufw: SSH permitido en el puerto $p (con límite de intentos)"
      else warn "No se pudo permitir SSH en el puerto $p: revísalo antes de cerrar la sesión remota."; fi
    done
  fi
  ufw default deny incoming
  ufw default allow outgoing
  ufw status | grep "Status: active" >/dev/null || ufw --force enable
  ok "ufw activo (entrante denegado, saliente permitido)"
}

mod_hardening() {
  install -Dm644 /dev/stdin /etc/sysctl.d/99-privacy.conf <<'CONF'
kernel.kptr_restrict = 2
kernel.dmesg_restrict = 1
# unprivileged_bpf_disabled: NO se toca. El kernel de Arch ya lo trae restringido y el sandbox de
# Chromium usa seccomp-BPF clásico, que no depende de este ajuste (antes se ponía a 0 = más inseguro).
net.core.bpf_jit_harden = 2
kernel.kexec_load_disabled = 1
kernel.yama.ptrace_scope = 1
fs.suid_dumpable = 0
fs.protected_fifos = 2
fs.protected_regular = 2
# rp_filter laxo (2): no rompe VPN ni rutas asimétricas
net.ipv4.conf.all.rp_filter = 2
net.ipv4.conf.default.rp_filter = 2
net.ipv4.conf.all.accept_redirects = 0
net.ipv4.conf.default.accept_redirects = 0
net.ipv4.conf.all.secure_redirects = 0
net.ipv4.conf.default.secure_redirects = 0
net.ipv4.conf.all.send_redirects = 0
net.ipv4.conf.default.send_redirects = 0
net.ipv4.conf.all.accept_source_route = 0
net.ipv4.conf.default.accept_source_route = 0
net.ipv4.icmp_echo_ignore_broadcasts = 1
net.ipv4.tcp_syncookies = 1
# tcp_rfc1337=1 congela el socket al recibir un FIN antes de tiempo: rompe
# conexiones salientes (proxies, VPN, some hosts). 0 = comportamiento normal.
net.ipv4.tcp_rfc1337 = 0
net.ipv6.conf.all.accept_redirects = 0
net.ipv6.conf.default.accept_redirects = 0
net.ipv6.conf.all.accept_source_route = 0
net.ipv6.conf.default.accept_source_route = 0
net.ipv6.conf.all.use_tempaddr = 2
net.ipv6.conf.default.use_tempaddr = 2
# No se toca unprivileged_userns_clone: el sandbox de Helium/Chromium/Firefox lo necesita.
CONF
  # sysctl --system devuelve error si alguna clave no se puede aplicar (p. ej. un
  # ajuste que el kernel no admite en caliente): no debe abortar el script.
  sysctl --system >/dev/null || warn "Algún sysctl no se pudo aplicar; revisa el aviso anterior."
  install -Dm644 /dev/stdin /etc/systemd/coredump.conf.d/10-privacy.conf <<'CONF'
[Coredump]
Storage=none
ProcessSizeMax=0
CONF
  # Protocolos y buses raros: superficie de ataque del kernel que un escritorio no usa.
  # «install … /usr/bin/false» impide también la carga manual o automática del módulo.
  install -Dm644 /dev/stdin /etc/modprobe.d/ink-hardening.conf <<'CONF'
# Protocolos de red en desuso (rara vez los necesitas; si usas SCTP/TIPC a propósito, borra la línea)
install dccp /usr/bin/false
install sctp /usr/bin/false
install rds /usr/bin/false
install tipc /usr/bin/false
# FireWire: permite leer la memoria por DMA con un cable (si usas una interfaz de audio FireWire, borra estas dos)
install firewire-core /usr/bin/false
install firewire-ohci /usr/bin/false
# Sistemas de archivos obsoletos que un escritorio no monta (el kernel parsearía imágenes manipuladas)
install cramfs /usr/bin/false
install freevxfs /usr/bin/false
install jffs2 /usr/bin/false
# Radioaficionado (AX.25): protocolos de red que casi nadie usa
install ax25 /usr/bin/false
install netrom /usr/bin/false
install rose /usr/bin/false
CONF
  ok "sysctl aplicado, coredumps desactivados y módulos de riesgo bloqueados"
}

revert() {
  rm -f /etc/systemd/resolved.conf.d/10-privacy.conf /etc/NetworkManager/conf.d/20-privacy.conf \
        /etc/NetworkManager/conf.d/10-dns-resolved.conf \
        /etc/sysctl.d/99-privacy.conf /etc/systemd/coredump.conf.d/10-privacy.conf \
        /etc/modprobe.d/ink-hardening.conf
  systemctl restart systemd-resolved 2>/dev/null || true
  systemctl is-active --quiet NetworkManager && systemctl restart NetworkManager || true
  # Devuelve /etc/resolv.conf a como estaba antes de activar DoT (si se guardó).
  if [ -e /etc/resolv.conf.ink-bak ] || [ -L /etc/resolv.conf.ink-bak ]; then
    mv -f /etc/resolv.conf.ink-bak /etc/resolv.conf
  fi
  sysctl --system >/dev/null || warn "sysctl --system terminó con errores (revisa arriba)."
  ok "Revertido. ufw no se toca (desactívalo con: sudo ufw disable)."
}

[[ "${1:-}" == "--revert" ]] && { revert; exit 0; }
mods=("$@"); [[ ${#mods[@]} -eq 0 ]] && mods=(dns network firewall hardening)
for m in "${mods[@]}"; do
  case "$m" in dns|network|firewall|hardening) echo "== $m =="; "mod_$m" ;; *) warn "Módulo desconocido: $m" ;; esac
done
ok "Listo. Comprueba: resolvectl status · sudo ufw status verbose"
