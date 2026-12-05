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

if sed -e ':a' -e '/\\$/N; s/\\\n//; ta' lib/sistema.sh | grep -E 'for servicio in NetworkManager' | grep -q 'systemd-oomd'; then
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

if sed -e ':a' -e '/\\$/N; s/\\\n//; ta' lib/sistema.sh | grep -q 'mountpoint -q /mnt'; then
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
# 8. ink-theme: el estado inicial de fábrica es Violeta con el acento
#    a596c8, no la tinta. `look` debe poder teñir desde ahí y `restore`
#    debe reaplicar el acento elegido sobre los archivos recién copiados.
# ---------------------------------------------------------------
th=$(mktemp -d)
mkdir -p "$th/home" "$th/cfg/labwc" "$th/cfg/waybar" "$th/state/ink" \
         "$th/data/themes/Ink/labwc" "$th/data/themes/Violeta/labwc" "$th/data/themes/Rosa/labwc"
printf 'accent #a596c8\n' > "$th/cfg/waybar/style.css"
for t in Ink Violeta Rosa; do printf 'border: #a596c8\n' > "$th/data/themes/$t/labwc/themerc"; done
cat > "$th/cfg/labwc/rc.xml" <<'EOF'
<labwc_config>
  <theme>
    <name>Violeta</name>
    <font><name>Mono</name></font>
  </theme>
</labwc_config>
EOF
printf 'violeta\n' > "$th/state/ink/accent"
printf 'a596c8\n' > "$th/state/ink/accent-hex"
theme_actual() { sed -n '/<theme>/,/<\/theme>/ { s/.*<name>\([^<]*\)<\/name>.*/\1/p; }' "$th/cfg/labwc/rc.xml" | head -n1; }
run_theme() {
    HOME="$th/home" XDG_CONFIG_HOME="$th/cfg" XDG_DATA_HOME="$th/data" \
        XDG_STATE_HOME="$th/state" INK_NO_RELOAD=1 "$PWD/$BIN/ink-theme" "$@" >/dev/null 2>&1
}
run_theme look
if [ "$(theme_actual)" = Rosa ] && [ "$(cat "$th/state/ink/accent-hex")" = dd9fb8 ] \
   && ! grep -q a596c8 "$th/data/themes/Ink/labwc/themerc"; then
    ok "ink-theme: el estado inicial Violeta pasa a Rosa y tiñe el acento"
else
    bad "ink-theme: el estado inicial Violeta no cambió a Rosa/rosa suave"
fi
run_theme look
if [ "$(theme_actual)" = Ink ] && [ "$(cat "$th/state/ink/accent-hex")" = fdfdfd ]; then
    ok "ink-theme: al volver a Ink se recupera la tinta"
else
    bad "ink-theme: al volver a Ink no se recuperó la tinta"
fi
# Reinstalar los dotfiles deja los archivos en el acento de fábrica; restore debe reaplicar el elegido.
printf 'accent #a596c8\n' > "$th/cfg/waybar/style.css"
for t in Ink Violeta Rosa; do printf 'border: #a596c8\n' > "$th/data/themes/$t/labwc/themerc"; done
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

exit "$fail"
