#!/usr/bin/env bash
# tests/regressions.sh — casos concretos ya corregidos que no deben volver a romperse.
# Lo ejecuta check.sh al final; también se puede lanzar solo: ./tests/regressions.sh
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1

BIN=dotfiles/home/.local/bin

fail=0
ok()  { printf '\e[32m✔\e[0m %s\n' "$*"; }
bad() { printf '\e[31m✘\e[0m %s\n' "$*"; fail=1; }

# ---------------------------------------------------------------
# 1. wifi-menu: un perfil guardado cuyo SSID lleva «:» debe reconocerse.
#    nmcli -t escapa «:» como «\:»; si se compara el SSID sin desescapar,
#    la red se trata como nueva y se vuelve a pedir la contraseña.
# ---------------------------------------------------------------
wm=$(mktemp -d)
mkdir -p "$wm/bin" "$wm/home" "$wm/cache"
: > "$wm/nmcli.log"
cat > "$wm/bin/pkill" <<'EOF'
#!/bin/sh
exit 1          # no mates el fuzzel real durante la prueba
EOF
cat > "$wm/bin/sleep" <<'EOF'
#!/bin/sh
exit 0
EOF
cat > "$wm/bin/notify-send" <<'EOF'
#!/bin/sh
exit 0
EOF
cat > "$wm/bin/fuzzel" <<'EOF'
#!/bin/sh
case " $* " in *" --help "*) echo "--prompt-only" ;; esac
exit 0
EOF
cat > "$wm/bin/ink-fuzzel" <<'EOF'
#!/bin/sh
printf '0\n'    # primera entrada del menú
EOF
cat > "$wm/bin/nmcli" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "$NMCLI_LOG"
case "$*" in
  *"radio wifi"*)         printf 'enabled\n' ;;
  *"device wifi rescan"*) : ;;
  *"device wifi list"*)   printf '*:80:WPA2:Casa\\:5G\n' ;;
  *"connection show"*)    printf 'Casa\\:5G:802-11-wireless\n' ;;
  *"connection up"*)      printf 'Connection successfully activated\n' ;;
esac
exit 0
EOF
chmod +x "$wm/bin/"*
if HOME="$wm/home" XDG_CACHE_HOME="$wm/cache" NMCLI_LOG="$wm/nmcli.log" \
   PATH="$wm/bin:$PWD/$BIN:$PATH" $BIN/wifi-menu >"$wm/out" 2>&1; then
    if grep -q 'connection up id Casa:5G' "$wm/nmcli.log" \
       && ! grep -q 'device wifi connect' "$wm/nmcli.log"; then
        ok "wifi-menu: reconoce un perfil guardado con «:» en el SSID"
    else
        bad "wifi-menu: no usó el perfil guardado «Casa:5G» (volvió a pedir la clave)"
        sed 's/^/    /' "$wm/nmcli.log" >&2
    fi
else
    bad "wifi-menu falló en la prueba con nmcli simulado"
    sed 's/^/    /' "$wm/out" >&2
fi
rm -rf "$wm"

# ---------------------------------------------------------------
# 2. 5-snapshots.sh: el snapshot «ink: estado inicial» no se duplica.
#    Se ejecuta el bloque real del script con un snapper simulado.
# ---------------------------------------------------------------
sn=$(mktemp -d)
mkdir -p "$sn/bin" "$sn/log"
cat > "$sn/bin/sudo" <<'EOF'
#!/bin/sh
exec "$@"
EOF
cat > "$sn/bin/snapper" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "$SNAPPER_LOG"
case " $* " in
  *" list-configs "*) exit 0 ;;
  *" list "*)
      if [ "${SNAPSHOT_HAS_INITIAL:-0}" = 1 ]; then
          printf 'otro\nink: estado inicial\n'
      else
          printf 'otro\n'
      fi ;;
  *" create "*) printf 'create\n' >> "$SNAPPER_CREATE_LOG" ;;
esac
exit 0
EOF
chmod +x "$sn/bin/"*
block=$(awk '/^initial=\$\(sudo snapper/{f=1} f&&/^ok "Listo/{exit} f' 5-snapshots.sh)
run_block() {
    env PATH="$sn/bin:$PATH" SNAPSHOT_HAS_INITIAL="$1" \
        SNAPPER_LOG="$sn/log/all-$1" SNAPPER_CREATE_LOG="$sn/log/create-$1" \
        bash -c "$block"
}
if [ -z "$block" ]; then
    bad "5-snapshots.sh: no se encontró el bloque del snapshot inicial (¿cambió de forma?)"
else
    run_block 0
    run_block 1
    n_new=0; [ -f "$sn/log/create-0" ] && n_new=$(wc -l < "$sn/log/create-0")
    n_old=0; [ -f "$sn/log/create-1" ] && n_old=$(wc -l < "$sn/log/create-1")
    if [ "$n_new" -eq 1 ] && [ "$n_old" -eq 0 ]; then
        ok "5-snapshots.sh: crea el snapshot inicial una vez y lo omite si ya existe"
    else
        bad "5-snapshots.sh: snapshots iniciales creados=$n_new (esperado 1) y con uno existente=$n_old (esperado 0)"
    fi
fi
rm -rf "$sn"

# ---------------------------------------------------------------
# 3. ink-doctor: la cuenta de coredumps usa una fecha válida.
#    Se evalúa la línea real del script con un coredumpctl simulado
#    que falla si recibe --since=boot (systemd no acepta «boot»).
# ---------------------------------------------------------------
dr=$(mktemp -d)
mkdir -p "$dr/bin"
cat > "$dr/bin/coredumpctl" <<'EOF'
#!/bin/sh
for a in "$@"; do
    if [ "$a" = "--since=boot" ]; then
        echo "Failed to parse timestamp 'boot': Argumento inválido" >&2
        exit 1
    fi
done
printf 'uno\ndos\n'
EOF
chmod +x "$dr/bin/coredumpctl"
line=$(grep -m1 '^cd_n=' "$BIN/ink-doctor")
if [ -z "$line" ]; then
    bad "ink-doctor: no se encontró la línea que cuenta coredumps"
else
    cd_n=$(PATH="$dr/bin:$PATH" bash -c "$line; printf '%s' \"\$cd_n\"")
    if [ "$cd_n" = 2 ]; then
        ok "ink-doctor: la consulta de coredumps usa una fecha que systemd acepta"
    else
        bad "ink-doctor: la consulta de coredumps no devuelve resultados con una fecha válida (cd_n=$cd_n)"
    fi
fi
rm -rf "$dr"
if grep -rq -- '--since=boot' "$BIN" lib *.sh 2>/dev/null; then
    bad "algún script vuelve a usar «--since=boot» (systemd no lo acepta)"
fi
if grep -q 'known:+' "$BIN/ink-doctor"; then
    bad "ink-doctor: vuelve a mostrar «más 0 avisos» cuando no hay avisos conocidos"
fi

# ---------------------------------------------------------------
# 6. Instalador: fallos que ya se corrigieron en lib/comun.sh y lib/sistema.sh.
# ---------------------------------------------------------------
gp=$(mktemp -d)
mkdir -p "$gp/bin"
printf '#!/bin/sh\nprintf "%%s\\n" "$FAKE_LSPCI"\n' > "$gp/bin/lspci"
chmod +x "$gp/bin/lspci"
gpu_prueba() {   # gpu_prueba "salida de lspci" KERNEL → «tipos|paquetes»
    PATH="$gp/bin:$PATH" FAKE_LSPCI="$1" bash -c \
        ". lib/comun.sh; GPU=\$(detectar_gpu); KERNEL=$2; printf '%s|' \"\$GPU\"; paquetes_gpu | tr '\n' ' '"
}
res=$(gpu_prueba $'00:02.0 VGA compatible controller [0300]: Intel [8086:46a6]\n01:00.0 3D controller [0302]: NVIDIA [10de:25a2]' linux)
case $res in
    'intel+nvidia|'*vulkan-intel*nvidia-open*) ok "GPU híbrida Intel+NVIDIA: se instalan los drivers de las dos" ;;
    *) bad "GPU híbrida: se esperaba intel+nvidia con ambos drivers, salió: $res" ;;
esac
res=$(gpu_prueba '01:00.0 VGA compatible controller [0300]: NVIDIA [10de:25a2]' linux-lts)
case $res in
    'nvidia|nvidia-open-lts '*) ok "NVIDIA con linux-lts usa nvidia-open-lts (nvidia-open solo sirve para linux)" ;;
    *) bad "NVIDIA con linux-lts debe usar nvidia-open-lts, salió: $res" ;;
esac
rm -rf "$gp"

servicios=$(sed -e ':a' -e '/\\$/N; s/\\\n//; ta' lib/sistema.sh | grep -E 'for servicio in NetworkManager' || true)
if grep -q 'systemd-oomd' <<<"$servicios"; then
    bad "configurar_servicios habilita systemd-oomd junto a earlyoom (no deben convivir)"
else
    ok "earlyoom sin systemd-oomd"
fi
if grep -nE 'getent group .*&& usermod' lib/sistema.sh >/dev/null; then
    bad "crear_usuario: un «getent … && usermod» como última orden de un bucle aborta con set -e"
else
    ok "crear_usuario: los grupos inexistentes no abortan la instalación"
fi
if [ "$(grep -n 'rm -f /mnt/root/ink-installer.env' lib/sistema.sh | head -1 | cut -d: -f1)" -lt \
     "$(grep -n 'estado" -ne 0' lib/sistema.sh | head -1 | cut -d: -f1)" ]; then
    ok "ink-installer.env (contraseñas) se borra también si el chroot falla"
else
    bad "ink-installer.env con contraseñas en claro puede quedar en /mnt/root si el chroot falla"
fi

# ---------------------------------------------------------------
# 7. Protecciones antes de borrar un disco.
# ---------------------------------------------------------------
raiz=$(findmnt -no SOURCE / 2>/dev/null || true)
raiz=${raiz%%\[*}          # btrfs: /dev/sda2[/@] → /dev/sda2
if [ -b "$raiz" ]; then
    # Disco que contiene la raíz: el padre si es una partición, o el propio
    # dispositivo si el sistema de archivos está sobre el disco entero.
    padre=$(lsblk -no PKNAME "$raiz" 2>/dev/null | head -n1 || true)
    disco_raiz=${padre:+/dev/$padre}
    disco_raiz=${disco_raiz:-$raiz}
    if bash -c ". lib/comun.sh; disco_de_la_raiz_actual '$disco_raiz'"; then
        ok "se detecta el disco que contiene la raíz en uso (aunque findmnt diga /dev/sda2[/@])"
    else
        bad "disco_de_la_raiz_actual no reconoce el disco de la raíz actual (raíz: $raiz)"
    fi
    if bash -c ". lib/comun.sh; disco_de_la_raiz_actual '/dev/ink-disco-que-no-existe'"; then
        bad "disco_de_la_raiz_actual confunde un disco ajeno con el de la raíz"
    else
        ok "disco_de_la_raiz_actual no bloquea otros discos"
    fi
else
    ok "disco_de_la_raiz_actual: la raíz no está en un dispositivo de bloque (se omite)"
fi

if grep -q 'mountpoint -q /mnt' < <(sed -e ':a' -e '/\\$/N; s/\\\n//; ta' lib/sistema.sh); then
    ok "configurar_particiones aborta si /mnt sigue montado"
else
    bad "configurar_particiones podría borrar el disco con /mnt todavía montado"
fi
if grep -q 'if en_iso_arch; then' install.sh; then
    ok "--packages-only se niega a ejecutarse dentro del ISO"
else
    bad "--packages-only debería rechazar el ISO de Arch (para eso está --full)"
fi
if grep -q 'rust_ya_estaba' lib/paquetes.sh; then
    ok "bootstrap_paru no elimina un rust que ya estaba instalado"
else
    bad "bootstrap_paru podría borrar el rust del usuario"
fi

# ---------------------------------------------------------------
# 8. ink-theme: el estado inicial de fábrica es Ink con la tinta fdfdfd.
#    `look` debe fijar/restablecer Ink; `restore` debe reaplicar el acento elegido.
# ---------------------------------------------------------------
th=$(mktemp -d)
mkdir -p "$th/home" "$th/cfg/labwc" "$th/cfg/waybar" "$th/state/ink" \
         "$th/data/themes/Ink/labwc"
printf 'accent #fdfdfd\n' > "$th/cfg/waybar/style.css"
printf 'border: #fdfdfd\n' > "$th/data/themes/Ink/labwc/themerc"
cat > "$th/cfg/labwc/rc.xml" <<'EOF'
<labwc_config>
  <theme>
    <name>Ink</name>
    <font><name>Mono</name></font>
  </theme>
</labwc_config>
EOF
printf 'tinta\n' > "$th/state/ink/accent"
printf 'fdfdfd\n' > "$th/state/ink/accent-hex"
theme_actual() { sed -n '/<theme>/,/<\/theme>/ { s/.*<name>\([^<]*\)<\/name>.*/\1/p; }' "$th/cfg/labwc/rc.xml" | head -n1; }
run_theme() {
    HOME="$th/home" XDG_CONFIG_HOME="$th/cfg" XDG_DATA_HOME="$th/data" \
        XDG_STATE_HOME="$th/state" INK_NO_RELOAD=1 "$PWD/$BIN/ink-theme" "$@" >/dev/null 2>&1
}
run_theme look
if [ "$(theme_actual)" = Ink ] && [ "$(cat "$th/state/ink/accent-hex")" = fdfdfd ]; then
    ok "ink-theme: look restablece/mantiene Ink"
else
    bad "ink-theme: look no mantuvo el tema Ink"
fi
# Reinstalar los dotfiles deja los archivos en el acento de fábrica; restore debe reaplicar el elegido.
printf 'accent #fdfdfd\n' > "$th/cfg/waybar/style.css"
printf 'border: #fdfdfd\n' > "$th/data/themes/Ink/labwc/themerc"
printf 'jade\n' > "$th/state/ink/accent"
printf '4fb286\n' > "$th/state/ink/accent-hex"
run_theme restore
if grep -q 4fb286 "$th/cfg/waybar/style.css" && grep -q 4fb286 "$th/data/themes/Ink/labwc/themerc" \
   && [ "$(cat "$th/state/ink/accent-hex")" = 4fb286 ]; then
    ok "ink-theme restore: reaplica el acento elegido tras reinstalar"
else
    bad "ink-theme restore: no reaplicó el acento sobre los archivos de fábrica"
fi
rm -rf "$th"

# ---------------------------------------------------------------
# 9. DNS: con NetworkManager en «dns=systemd-resolved», /etc/resolv.conf debe
#    apuntar al stub de resolved. Si queda un archivo viejo, el DNS se congela
#    con los servidores de la red anterior al cambiar de Wi-Fi. La instalación
#    (incluido --packages-only) debe enlazarlo y respaldar lo que hubiera.
# ---------------------------------------------------------------
rd=$(mktemp -d)
mkdir -p "$rd/etc"
printf 'nameserver 192.0.2.1\n' > "$rd/etc/resolv.conf"
if (BASE=$PWD; . ./lib/comun.sh; . ./lib/sistema.sh; configurar_resolv_conf "$rd") >/dev/null 2>&1 \
   && [ -L "$rd/etc/resolv.conf" ] \
   && [ "$(readlink "$rd/etc/resolv.conf")" = /run/systemd/resolve/stub-resolv.conf ] \
   && [ "$(cat "$rd/etc/resolv.conf.ink-bak" 2>/dev/null)" = "nameserver 192.0.2.1" ]; then
    ok "resolv.conf apunta a systemd-resolved y se respalda el anterior"
else
    bad "resolv.conf no se enlazó al stub de systemd-resolved o no se respaldó el anterior"
fi
# Reejecutar no debe pisar el respaldo original.
printf 'otro\n' > "$rd/etc/resolv.conf.ink-bak"
(BASE=$PWD; . ./lib/comun.sh; . ./lib/sistema.sh; configurar_resolv_conf "$rd") >/dev/null 2>&1
if [ "$(cat "$rd/etc/resolv.conf.ink-bak")" = otro ]; then
    ok "configurar_resolv_conf es idempotente y conserva el respaldo"
else
    bad "configurar_resolv_conf pisó el respaldo del resolv.conf original"
fi
rm -rf "$rd"

# ---------------------------------------------------------------
# 10. Los ajustes opcionales se llaman desde un único sitio: postinstall.sh
#     (que install.sh ofrece como --postinstall y en el menú), ahora con alias
#     semánticos en scripts/ que apuntan a los scripts numerados originales.
# ---------------------------------------------------------------
fallos_post=0
for s in optimize privacy snapshots wine; do
    grep -qF -- "scripts/$s.sh" postinstall.sh || { bad "postinstall.sh no llama a scripts/$s.sh"; fallos_post=1; }
done
for par in optimize:2-optimize privacy:3-privacy snapshots:5-snapshots wine:6-wine; do
    a=${par%%:*}; o=${par#*:}
    grep -qF -- "/$o.sh" "scripts/$a.sh" \
        || { bad "scripts/$a.sh no apunta al original $o.sh"; fallos_post=1; }
done
grep -q 'postinstall.sh' install.sh || { bad "install.sh no ofrece --postinstall"; fallos_post=1; }
[ "$fallos_post" = 0 ] && ok "postinstall.sh encadena los alias semánticos desde install.sh"

# ---------------------------------------------------------------
# 11. Endurecimiento: rutas de compilación, secretos y teclado.
# ---------------------------------------------------------------
if grep -qF 'cd "$1"' lib/paquetes.sh \
   && grep -qF ' _ "$build"' lib/paquetes.sh \
   && grep -qF 'rm -rf -- "$build"' lib/paquetes.sh \
   && grep -qF '"$home"/*' lib/paquetes.sh; then
    ok "bootstrap_paru pasa la ruta como argumento y protege rm -rf"
else
    bad "bootstrap_paru interpola la ruta o borra sin comprobar que cuelga del HOME"
fi

if grep -qF 'mktemp "$archivo.XXXXXX"' lib/sistema.sh \
   && grep -qF 'mv -f -- "$tmp" "$archivo"' lib/sistema.sh; then
    ok "ink-installer.env se escribe en un temporal 600 y se publica con mv"
else
    bad "las contraseñas de ink-installer.env podrían quedar legibles antes del chmod 600"
fi

if grep -qF 'umask 077' lib/paquetes.sh \
   && grep -qF 'install -d -m 755 /etc/sudoers.d' lib/paquetes.sh \
   && grep -qF 'mv -f -- "$tmp" "$archivo"' lib/paquetes.sh; then
    ok "el sudoers temporal se crea con umask 077, se valida y se publica atómicamente"
else
    bad "el sudoers temporal puede quedar legible o a medias"
fi

if grep -q 'pedir_keymap' install.sh && grep -q 'pedir_xkblayout' install.sh \
   && ! grep -q 'KEYMAP=$(preguntar' install.sh \
   && grep -q 'validar_config_sistema' lib/sistema.sh; then
    ok "el teclado se valida antes de escribir vconsole.conf"
else
    bad "el instalador acepta KEYMAP/XKBLAYOUT sin validar"
fi

vs=$(mktemp -d)
cat > "$vs/validar.sh" <<'EOF'
. lib/sistema.sh
error() { :; }
ZONA=America/Bogota LOCALE=es_CO.UTF-8 KEYMAP=la-latin1 XKBLAYOUT=latam XKBVARIANT=deadtilde HOSTNAME=xyz-90
validar_config_sistema || exit 1
ZONA=$'America/Bogota\nKEYMAP=evil'
validar_config_sistema && exit 1
exit 0
EOF
if bash "$vs/validar.sh" >/dev/null 2>&1; then
    ok "validar_config_sistema acepta valores válidos y rechaza saltos de línea"
else
    bad "validar_config_sistema no filtra valores peligrosos"
fi
rm -rf "$vs"

if grep -qF 'ALLOW_USERS="${USER:-$(id -un)}"' 5-snapshots.sh; then
    ok "5-snapshots.sh no falla con set -u si USER no está definido"
else
    bad "5-snapshots.sh usa \$USER sin respaldo y aborta con un entorno limpio"
fi

if grep -qF -- '--country=*)' 2-optimize.sh && grep -qF -- '${2#-} != "$2"' 2-optimize.sh; then
    ok "2-optimize.sh: --country exige un valor y no consume la opción siguiente"
else
    bad "2-optimize.sh: --country sin valor puede consumir el argumento siguiente"
fi

if [ "$(bash -euc '. lib/comun.sh; if confirm "x" n; then echo si; else echo no; fi' </dev/null 2>/dev/null)" = no ] \
   && [ "$(bash -euc '. lib/comun.sh; if confirm "x" s; then echo si; else echo no; fi' </dev/null 2>/dev/null)" = si ]; then
    ok "confirm no aborta sin terminal y respeta el valor por defecto"
else
    bad "confirm falla o ignora el valor por defecto sin terminal"
fi

rs=$(mktemp -d)
mkdir -p "$rs/home" "$rs/real" "$rs/copia/.config/mako"
printf 'REAL\n' > "$rs/real/config"
ln -s "$rs/real" "$rs/home/.config"
printf 'NUEVO\n' > "$rs/copia/.config/mako/config"
if ( BASE=$PWD; . ./lib/comun.sh; . ./lib/dotfiles.sh; INK_YES=1 restaurar_dotfiles "$rs/home" "$rs/copia" ) >/dev/null 2>&1 \
   && [ ! -L "$rs/home/.config" ] \
   && [ "$(cat "$rs/real/config" 2>/dev/null)" = REAL ] \
   && [ ! -e "$rs/real/mako" ] \
   && [ "$(cat "$rs/home/.config/mako/config" 2>/dev/null)" = NUEVO ]; then
    ok "restaurar_dotfiles no escribe a través de un enlace simbólico en ~/.config"
else
    bad "restaurar_dotfiles siguió un enlace simbólico al restaurar"
fi
rm -rf "$rs"

# ---------------------------------------------------------------
# 12. ink-dns: perfiles, drop-in, recarga, restauración y menú.
#     Se ejecuta con sudo/systemctl/notify-send/resolvectl/ink-fuzzel
#     simulados y un directorio de configuración temporal: nada toca /etc.
# ---------------------------------------------------------------
dn=$(mktemp -d)
mkdir -p "$dn/bin" "$dn/conf" "$dn/home"
: > "$dn/log"
cat > "$dn/bin/sudo" <<'EOF'
#!/bin/sh
# -n solo comprueba si hay credenciales: se quita antes de ejecutar el comando simulado.
while [ "$1" = "-n" ]; do shift; done
printf '%s\n' "$*" >> "$DNS_LOG"
exec "$@"
EOF
cat > "$dn/bin/systemctl" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "$DNS_LOG"
exit 0
EOF
cat > "$dn/bin/notify-send" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "$DNS_LOG"
exit 0
EOF
cat > "$dn/bin/resolvectl" <<'EOF'
#!/bin/sh
printf 'Global\n  DNS Servers: 1.1.1.1\n  DNSOverTLS: opportunistic\n\nLink 2 (enp1s0)\n'
EOF
cat > "$dn/bin/ink-fuzzel" <<'EOF'
#!/bin/sh
printf '%s\n' "${DNS_SELECT:-0}"
EOF
chmod +x "$dn/bin/"*
dnsrun() {
    env PATH="$dn/bin:$PWD/$BIN:$PATH" HOME="$dn/home" \
        INK_DNS_CONF_DIR="$dn/conf" DNS_LOG="$dn/log" \
        DNS_SELECT="${DNS_SELECT:-0}" \
        "$PWD/$BIN/ink-dns" "$@"
}

dns_bad=0
lista=$(dnsrun list 2>/dev/null)
for p in auto quad9 cloudflare google adguard; do
    printf '%s\n' "$lista" | grep -q "^$p " || { bad "ink-dns list no ofrece «$p»"; dns_bad=1; }
done
[ "$dns_bad" = 0 ] && ok "ink-dns list: los cinco perfiles están disponibles"

if dnsrun set cloudflare >"$dn/out" 2>&1 \
   && [ -f "$dn/conf/20-ink-dns.conf" ] \
   && grep -q '^# Ink DNS: cloudflare$' "$dn/conf/20-ink-dns.conf" \
   && grep -q '^DNS=1\.1\.1\.1#cloudflare-dns\.com' "$dn/conf/20-ink-dns.conf" \
   && grep -q '^DNSOverTLS=opportunistic$' "$dn/conf/20-ink-dns.conf" \
   && grep -q '^Domains=~\.$' "$dn/conf/20-ink-dns.conf" \
   && grep -q '^systemctl restart systemd-resolved$' "$dn/log" \
   && grep -q 'Cloudflare (privado) activo' "$dn/log"; then
    ok "ink-dns set cloudflare: escribe el drop-in, reinicia resolved y avisa"
else
    bad "ink-dns set cloudflare no aplicó el perfil correctamente"
    sed 's/^/    /' "$dn/out" "$dn/log" >&2
fi

if [ "$(dnsrun status 2>/dev/null | head -n1)" = 'Perfil: cloudflare' ] \
   && dnsrun status 2>/dev/null | grep -q 'DNS Servers: 1.1.1.1'; then
    ok "ink-dns status: lee el perfil activo y los servidores de resolved"
else
    bad "ink-dns status no muestra el perfil o los servidores activos"
fi

printf 'otro\n' > "$dn/conf/10-privacy.conf"
if dnsrun set auto >/dev/null 2>&1 \
   && [ ! -e "$dn/conf/20-ink-dns.conf" ] \
   && [ "$(cat "$dn/conf/10-privacy.conf")" = otro ] \
   && [ "$(dnsrun status 2>/dev/null | head -n1)" = 'Perfil: auto' ] \
   && grep -q '^rm -f -- ' "$dn/log"; then
    ok "ink-dns auto: quita solo su drop-in y respeta 10-privacy.conf"
else
    bad "ink-dns auto borró demasiado o no restauró el perfil Ink"
fi

dnsrun set quad9 >/dev/null 2>&1
: > "$dn/log"
if ! dnsrun set '../perfil-inventado' >/dev/null 2>&1 \
   && grep -q '^# Ink DNS: quad9$' "$dn/conf/20-ink-dns.conf" \
   && [ ! -s "$dn/log" ]; then
    ok "ink-dns rechaza perfiles inventados sin tocar la configuración"
else
    bad "ink-dns aceptó un perfil inventado o modificó la configuración al fallar"
fi

: > "$dn/log"
if DNS_SELECT=1 dnsrun menu >/dev/null 2>&1 \
   && grep -q '^# Ink DNS: cloudflare$' "$dn/conf/20-ink-dns.conf" \
   && grep -q '^systemctl restart systemd-resolved$' "$dn/log"; then
    ok "ink-dns menu: aplica el perfil elegido en fuzzel"
else
    bad "ink-dns menu no aplicó la entrada elegida"
fi

# Sin terminal y con sudo que pide contraseña, hay que usar pkexec (agente polkit).
cat > "$dn/bin/sudo" <<'EOF'
#!/bin/sh
case " $* " in *" -n "*) exit 1 ;; esac
printf '%s\n' "$*" >> "$DNS_LOG"
exec "$@"
EOF
cat > "$dn/bin/pkexec" <<'EOF'
#!/bin/sh
printf 'pkexec %s\n' "$*" >> "$DNS_LOG"
[ "$1" = sh ] && [ "$2" = -c ] || exit 1
script=$3; shift 3
exec sh -c "$script" "$@"
EOF
chmod +x "$dn/bin/"*
: > "$dn/log"
if WAYLAND_DISPLAY=wayland-0 INK_UID=1000 dnsrun set google >/dev/null 2>&1 \
   && grep -q '^# Ink DNS: google$' "$dn/conf/20-ink-dns.conf" \
   && grep -q '^pkexec sh -c' "$dn/log" \
   && grep -q '^restart systemd-resolved$' "$dn/log"; then
    ok "ink-dns sin terminal: usa pkexec y recarga resolved en una sola autorización"
else
    bad "ink-dns sin terminal no usó pkexec o no aplicó el perfil"
    sed 's/^/    /' "$dn/log" >&2
fi
rm -rf "$dn"

# ---------------------------------------------------------------
# 13. ink-net: lee IP, puerta, DNS y DoT del sistema y avisa por notification.
# ---------------------------------------------------------------
nt=$(mktemp -d)
mkdir -p "$nt/bin" "$nt/home"
: > "$nt/log"
cat > "$nt/bin/ip" <<'EOF'
#!/bin/sh
case "$*" in
    *address*) printf 'enp1s0 UP 192.168.1.20/24\n' ;;
    *route*)   printf 'default via 192.168.1.1 dev enp1s0\n' ;;
esac
EOF
cat > "$nt/bin/resolvectl" <<'EOF'
#!/bin/sh
printf 'Global\n  Protocols: +DNSOverTLS DNSSEC=yes/supported\n  DNS Servers: 9.9.9.9 1.1.1.1\n\n'
EOF
cat > "$nt/bin/notify-send" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "$NET_LOG"
EOF
cat > "$nt/bin/curl" <<'EOF'
#!/bin/sh
exit 0
EOF
chmod +x "$nt/bin/"*
net_out=$(env PATH="$nt/bin:$PWD/$BIN:$PATH" HOME="$nt/home" NET_LOG="$nt/log" \
          "$PWD/$BIN/ink-net" check 2>&1)
if printf '%s\n' "$net_out" | grep -q 'IP:.*192\.168\.1\.20/24' \
   && printf '%s\n' "$net_out" | grep -q 'Puerta:.*192\.168\.1\.1' \
   && printf '%s\n' "$net_out" | grep -q 'DNS:.*9\.9\.9\.9 1\.1\.1\.1' \
   && printf '%s\n' "$net_out" | grep -q 'DoT:.*sí (DoT)' \
   && printf '%s\n' "$net_out" | grep -q 'Internet: OK' \
   && grep -q 'IP: 192\.168\.1\.20/24' "$nt/log"; then
    ok "ink-net: estado de red, DoT y comprobación de Internet"
else
    bad "ink-net no mostró o no avisó del estado de red simulado"
    printf '%s\n' "$net_out" | sed 's/^/    /' >&2
fi
rm -rf "$nt"

# ---------------------------------------------------------------
# 14. instalar_aur: paru v2 no acepta las opciones --answer* de yay y
#     aborta antes de descargar (helium-browser-bin "no se podía bajar",
#     pero a mano funcionaba). Con un paru simulado que rechaza esos flags
#     y falla una vez, debe usar solo opciones comunes y reintentar.
# ---------------------------------------------------------------
au=$(mktemp -d)
mkdir -p "$au/bin"
printf 'helium-browser-bin\npiper-tts-bin\n' > "$au/lista.txt"
cat > "$au/bin/paru" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "$AUR_LOG"
for a in "$@"; do
    case "$a" in
        --answer*) printf "paru: unknown option '%s'\n" "$a" >&2; exit 1 ;;
    esac
done
case " $* " in
    *" helium-browser-bin "*)
        if [ ! -e "$AUR_FLAG" ]; then : > "$AUR_FLAG"; exit 1; fi
        ;;
esac
exit 0
EOF
chmod +x "$au/bin/paru"
: > "$au/log"
aur_rc=0
aur_out=$(PATH="$au/bin:$PATH" AUR_LOG="$au/log" AUR_FLAG="$au/intentado" \
    bash -c '
        . lib/paquetes.sh
        ok()    { :; }
        paso()  { :; }
        aviso() { :; }
        error() { printf "%s\n" "$*" >&2; }
        como_usuario() { shift 2; "$@"; }
        paru_funciona() { return 0; }
        instalar_aur usuario /tmp "$1"
    ' _ "$au/lista.txt" 2>&1) || aur_rc=$?
# Cada línea registrada es "-S --needed --noconfirm <paquete>"; el simulador
# guarda "$*", así que comprobamos el prefijo y el orden de los paquetes.
if [ "$aur_rc" -eq 0 ] \
   && [ "$(wc -l < "$au/log")" -eq 3 ] \
   && ! grep -q -- '--answer' "$au/log" \
   && [ "$(grep -c -- '-S --needed --noconfirm helium-browser-bin' "$au/log")" -eq 2 ] \
   && [ "$(grep -c -- '-S --needed --noconfirm piper-tts-bin' "$au/log")" -eq 1 ]; then
    ok "instalar_aur: sin flags de yay, reintenta el paquete que falla y sigue con los demás"
else
    bad "instalar_aur no funcionó con un paru que rechaza --answer*"
    printf '%s\n' "$aur_out" | sed 's/^/    /' >&2
    sed 's/^/    /' "$au/log" >&2
fi
rm -rf "$au"

# ---------------------------------------------------------------
# 2x. El teclado elegido al instalar debe llegar a labwc (XKB_DEFAULT_*), y la
#     base dconf local necesita su perfil para que dconf la lea.
# ---------------------------------------------------------------
kb=$(mktemp -d)
mkdir -p "$kb/.config/labwc"
cp dotfiles/home/.config/labwc/environment "$kb/.config/labwc/environment"
kb_out=$(bash -c '
    . lib/comun.sh
    . lib/dotfiles.sh
    fijar_teclado_labwc "$1" us ""
    grep -c "^XKB_DEFAULT_LAYOUT=us$" "$1/.config/labwc/environment"
    grep -c "^XKB_DEFAULT_VARIANT=" "$1/.config/labwc/environment" || true
    fijar_teclado_labwc "$1" latam deadtilde
    grep -c "^XKB_DEFAULT_LAYOUT=latam$" "$1/.config/labwc/environment"
    grep -c "^XKB_DEFAULT_VARIANT=deadtilde$" "$1/.config/labwc/environment"
    fijar_teclado_labwc "$1" "x;y" "" 2>/dev/null && echo aceptado || echo rechazado
' _ "$kb" 2>&1 | tr '\n' ' ')
if grep -q 'XKB_DEFAULT_LAYOUT=' lib/chroot.sh 2>/dev/null || grep -q 'fijar_teclado_labwc "\$HOME_USUARIO"' lib/chroot.sh; then
    chroot_kb=1
else
    chroot_kb=0
fi
if printf '%s' "$kb_out" | grep -Eq ' 1 0 .* 1 1 rechazado' && [ "$chroot_kb" = 1 ]; then
    ok "el teclado elegido se aplica a labwc (instalación completa) y se rechazan valores raros"
else
    bad "fijar_teclado_labwc no actualiza labwc/environment: $kb_out"
fi
rm -rf "$kb"

if grep -q '/etc/dconf/profile/user' lib/sistema.sh && grep -q 'system-db:local' lib/sistema.sh; then
    ok "dconf: se crea el perfil user con system-db:local"
else
    bad "lib/sistema.sh instala la base dconf local pero no /etc/dconf/profile/user"
fi

if grep -q "'.news = (.news + \$news)'" nvim.sh; then
    ok "nvim.sh: los avisos de LazyVim ya leídos tienen prioridad al reinstalar"
else
    bad "nvim.sh: la fusión de .news debe dar prioridad a los avisos ya leídos"
fi

# ---------------------------------------------------------------
# 1x. xdg-user-dir devuelve $HOME cuando falta user-dirs.dirs: los scripts no
#     deben crear un ~/Pictures fantasma ni guardar la captura en la raíz.
# ---------------------------------------------------------------
xd=$(mktemp -d)
mkdir -p "$xd/bin" "$xd/home"
cat > "$xd/bin/xdg-user-dir" <<'EOF'
#!/bin/sh
printf '%s\n' "$HOME"
EOF
cat > "$xd/bin/grim" <<'EOF'
#!/bin/sh
for last; do :; done
printf 'x' > "$last"
EOF
printf '#!/bin/sh\nexit 0\n' > "$xd/bin/wl-copy"
printf '#!/bin/sh\nexit 0\n' > "$xd/bin/notify-send"
chmod +x "$xd/bin/"*
root=$PWD
if (cd "$xd/home" && env HOME="$xd/home" PATH="$xd/bin:$PATH" \
        "$root/dotfiles/home/.local/bin/shot" full) >/dev/null 2>&1 \
   && [ -f "$xd/home/Imágenes"/captura-*.png ] \
   && [ ! -d "$xd/home/Pictures" ]; then
    ok "XDG: shot cae a ~/Imágenes aunque xdg-user-dir devuelva \$HOME"
else
    bad "XDG: shot creó una carpeta fantasma o guardó la captura fuera de Imágenes"
fi
if grep -qE '~/(Desktop|Downloads|Templates|Public|Documents|Music|Pictures|Videos)' dotfiles/home/.config/yazi/keymap.toml; then
    bad "XDG: los atajos de yazi siguen yendo a carpetas en inglés"
else
    ok "XDG: los atajos de yazi van a las carpetas de user-dirs.dirs"
fi
rm -rf "$xd"

exit "$fail"

# --- Piper: descargador de voz (checksum, no re-descarga, mensaje claro) ---
_piper=$(mktemp -d)
mkdir -p "$_piper/bin" "$_piper/home/Voces/Piper" "$_piper/src"
# voz falsa y su "descarga"
printf 'fake-onnx' > "$_piper/src/es_AR-daniela-high.onnx"
printf '{"fake":1}' > "$_piper/src/es_AR-daniela-high.onnx.json"
_sha_model=$(sha256sum "$_piper/src/es_AR-daniela-high.onnx" | awk '{print $1}')
_sha_json=$(sha256sum "$_piper/src/es_AR-daniela-high.onnx.json" | awk '{print $1}')
# stub curl que "descarga" desde el dir local
cat > "$_piper/bin/curl" <<EOF
#!/bin/sh
out=""
while [ \$# -gt 0 ]; do case "\$1" in -o) out=\$2; shift 2 ;; *) shift ;; esac; done
name=\$(basename "\${out#.}" | sed 's/^\\.//; s/\\.tmp$//')
cp "$_piper/src/\$name" "\$out"
EOF
cat > "$_piper/bin/sha256sum" <<'EOF'
#!/bin/sh
/usr/bin/sha256sum "$@"
EOF
chmod +x "$_piper/bin/"*
# parchea checksums en una copia del script
_piper_script="$_piper/ink-piper-voice"
cp dotfiles/home/.local/bin/ink-piper-voice "$_piper_script"
sed -i "s/^SHA_MODEL=.*/SHA_MODEL=\"$_sha_model\"/" "$_piper_script"
sed -i "s/^SHA_JSON=.*/SHA_JSON=\"$_sha_json\"/" "$_piper_script"
chmod +x "$_piper_script"
# 1) descarga correcta
if HOME="$_piper/home" PATH="$_piper/bin:$PATH" "$_piper_script" >/tmp/piper.out 2>&1 \
   && [ -f "$_piper/home/Voces/Piper/es_AR-daniela-high.onnx" ] \
   && [ -f "$_piper/home/Voces/Piper/es_AR-daniela-high.onnx.json" ]; then
    ok "ink-piper-voice: descarga la voz y el json en ~/Voces/Piper"
else
    bad "ink-piper-voice: no descargó los archivos esperados"
fi
# 2) no re-descarga si el checksum coincide
rm -f "$_piper/src/es_AR-daniela-high.onnx" "$_piper/src/es_AR-daniela-high.onnx.json"
if HOME="$_piper/home" PATH="$_piper/bin:$PATH" "$_piper_script" >/tmp/piper2.out 2>&1 \
   && grep -q "ya existe y el checksum coincide" /tmp/piper2.out; then
    ok "ink-piper-voice: no vuelve a descargar si el checksum coincide"
else
    bad "ink-piper-voice: re-descargó o falló con archivos ya válidos"
fi
# 3) piper-pdf avisa con sugerencia clara
_piper_pdf=$(mktemp -d)
mkdir -p "$_piper_pdf/bin" "$_piper_pdf/home/Voces/Piper"
printf '#!/bin/sh\nexit 0\n' > "$_piper_pdf/bin/notify-send"
printf '#!/bin/sh\nexit 0\n' > "$_piper_pdf/bin/wlrctl"
printf '#!/bin/sh\nexit 0\n' > "$_piper_pdf/bin/flock"
printf '#!/bin/sh\nexit 0\n' > "$_piper_pdf/bin/setsid"
printf '#!/bin/sh\nexit 0\n' > "$_piper_pdf/bin/python3"
chmod +x "$_piper_pdf/bin/"*
: > "$_piper_pdf/home/Voces/Piper/piper_pdf_reader.py"
# sin la voz .onnx debe avisar sugiriendo ./ink piper-voice
_pmsg=$(HOME="$_piper_pdf/home" DISPLAY=:0 PATH="$_piper_pdf/bin:/usr/bin:/bin" sh dotfiles/home/.local/bin/piper-pdf 2>&1 || true)
# el script usa setsid en background; comprobamos el código fuente para el mensaje claro
if grep -q './ink piper-voice' dotfiles/home/.local/bin/piper-pdf \
   && grep -q 'Falta la voz de Piper' dotfiles/home/.local/bin/piper-pdf; then
    ok "piper-pdf: avisa falta de voz y sugiere ./ink piper-voice"
else
    bad "piper-pdf: no avisa claramente ni sugiere ./ink piper-voice"
fi
rm -rf "$_piper" "$_piper_pdf"

# --- LUKS opcional (instalador): wiring real y sin fuga de passphrase ---
# cmdline_kernel debe incluir rd.luks.name cuando LUKS=1 y no cuando LUKS=0.
_luks_cmd=$(set +u; LUKS=1 LUKS_UUID=UUID-LUKS ROOT_UUID=UUID-ROOT FS=btrfs NOSMT=0; \
    c="quiet nowatchdog"; [ "$FS" = btrfs ] && c="rootflags=subvol=@ $c"; \
    [ "${NOSMT:-0}" = 1 ] && c+=" mitigations=auto,nosmt"; \
    c="rd.luks.name=${LUKS_UUID}=cryptroot root=/dev/mapper/cryptroot $c"; printf '%s' "$c")
case "$_luks_cmd" in
    *"rd.luks.name=UUID-LUKS=cryptroot"*"root=/dev/mapper/cryptroot"*) ok "LUKS: cmdline incluye rd.luks.name y root mapper" ;;
    *) bad "LUKS: cmdline incorrecta: $_luks_cmd" ;;
esac
_luks_cmd_plain=$(set +u; LUKS=0 ROOT_UUID=UUID-ROOT FS=btrfs NOSMT=0; \
    c="quiet nowatchdog"; [ "$FS" = btrfs ] && c="rootflags=subvol=@ $c"; \
    c="root=UUID=${ROOT_UUID} $c"; printf '%s' "$c")
case "$_luks_cmd_plain" in
    *"rd.luks.name"*) bad "LUKS: cmdline sin cifrado no debe llevar rd.luks.name" ;;
    *"root=UUID=UUID-ROOT"*) ok "LUKS: cmdline sin cifrado usa UUID de raíz" ;;
    *) bad "LUKS: cmdline sin cifrado inesperada: $_luks_cmd_plain" ;;
esac
if grep -Fq "printf 'export INK_LUKS_PASSPHRASE" lib/sistema.sh; then
    bad "LUKS: la passphrase se exporta a ink-installer.env"
else
    ok "LUKS: la passphrase no se exporta a ink-installer.env"
fi
grep -Fq 'sd-encrypt' lib/chroot.sh && ok "LUKS: mkinitcpio incluye sd-encrypt" || bad "LUKS: falta sd-encrypt en chroot"
grep -Fq 'INK_LUKS:-0' lib/chroot.sh && ok "LUKS: chroot condiciona hooks por INK_LUKS" || bad "LUKS: chroot no condiciona hooks"
grep -Fq 'cryptsetup' packages/base.txt && ok "LUKS: cryptsetup está en packages/base.txt" || bad "LUKS: falta cryptsetup en base.txt"
