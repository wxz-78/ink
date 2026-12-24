#!/usr/bin/env bash
# check.sh — verificación del proyecto unificado Ink (sin instalar nada).
#
#   · sintaxis de todos los scripts (sh -n o bash -n; shellcheck si está)
#   · XML (rc.xml, menu.xml), JSONC (waybar, fastfetch), JSON y Lua de Neovim
#   · permisos, shebang y saltos de línea CRLF
#   · chuleta de atajos (bin/keys) contra rc.xml, duplicados y comandos propios
#   · que cada programa usado por las configs esté en packages/*.txt
#   · guardias de Wine, optimización, privacidad y limpieza
#   · librerías comunes (lib/comun.sh, lib/hwscan.sh)
#   · escaneo de hardware contra un /sys simulado
#   · despliegue real de dotfiles en un HOME temporal (idempotente)
#   · prueba de humo de Neovim (si hay plugins) y regresiones concretas
#
# Uso:  ./check.sh        (sale con error si algo falla)
set -uo pipefail
cd "$(dirname "$0")" || exit 1

ROOT=$PWD
HOME_DIR=dotfiles/home
CONF=$HOME_DIR/.config
BIN=$HOME_DIR/.local/bin
fail=0
ok()   { printf '\e[32m✔\e[0m %s\n' "$*"; }
bad()  { printf '\e[31m✘\e[0m %s\n' "$*"; fail=1; }
skip() { printf '\e[2m· %s\e[0m\n' "$*"; }

# ---------------------------------------------------------------- sintaxis shell
SKIPPED=0
for f in *.sh ink scripts/*.sh lib/*.sh tests/*.sh herramientas/*.sh "$BIN"/* "$CONF/labwc/autostart"; do
    [ -f "$f" ] || continue
    case $f in
        lib/*|tests/*|herramientas/*) syntax=bash ;;
        *) if head -n1 "$f" | grep -q 'bash'; then syntax="bash"; else syntax="sh"; fi ;;
    esac
    out=$($syntax -n "$f" 2>&1) && ok "sintaxis $f" || bad "$f: $out"
done
if command -v shellcheck >/dev/null 2>&1; then
    if shellcheck -S warning -x *.sh ink scripts/*.sh lib/*.sh tests/*.sh herramientas/*.sh "$BIN"/* "$CONF/labwc/autostart" >/dev/null 2>&1; then
        ok "shellcheck"
    else
        bad "shellcheck reporta avisos (ejecútalo a mano para verlos)"
    fi
else
    skip "shellcheck no instalado: se omite (instala: shellcheck)"
    SKIPPED=$((SKIPPED+1))
fi

# ---------------------------------------------------------------- estructura unificada
estruct_bad=0
for f in ink install.sh dotfiles.sh postinstall.sh nvim.sh check.sh 2-optimize.sh 3-privacy.sh 4-cleanup.sh \
         5-snapshots.sh 6-wine.sh scripts/optimize.sh scripts/privacy.sh scripts/cleanup.sh \
         scripts/snapshots.sh scripts/wine.sh lib/comun.sh lib/paquetes.sh lib/sistema.sh lib/dotfiles.sh \
         lib/chroot.sh lib/hwscan.sh lib/asistente.sh tests/simulacion.sh tests/regressions.sh tests/smoke.lua \
         herramientas/verificar.sh packages/base.txt packages/sistema.txt packages/escritorio.txt \
         packages/aur.txt; do
    [ -e "$f" ] || { bad "falta $f en el proyecto unificado"; estruct_bad=1; }
done
[ -d system/ink ] && { bad "system/ink/ sigue existiendo (duplica lib/comun.sh y lib/hwscan.sh)"; estruct_bad=1; }
obsoletas=$(grep -rIn --exclude-dir=.git --include='*.sh' --include='*.md' --include='*.txt' --exclude=check.sh \
    -e '1-install\.sh' -e 'system/ink' -e 'arch-ink-installer' -e 'test/regressions' . || true)
[ -z "$obsoletas" ] || { bad "rutas obsoletas del proyecto anterior:"; printf '%s\n' "$obsoletas" | sed 's/^/    /'; estruct_bad=1; }
[ "$estruct_bad" = 0 ] && ok "estructura unificada (instalador + escritorio + Neovim), sin rutas obsoletas"

if bash tests/simulacion.sh >/dev/null; then ok "simulación del asistente: todos los datos llegan al sistema nuevo"
else bad "simulación del asistente (tests/simulacion.sh)"; fi

# ---------------------------------------------------------------- fish
if command -v fish >/dev/null 2>&1; then
    fish --no-execute "$CONF/fish/config.fish" 2>/dev/null && ok "sintaxis config.fish" \
        || bad "config.fish tiene errores de sintaxis (fish --no-execute)"
else
    skip "fish no instalado: se omite la sintaxis de config.fish (instala: fish)"
    SKIPPED=$((SKIPPED+1))
fi

# ---------------------------------------------------------------- permisos de bin
for f in "$BIN"/*; do
    [ -f "$f" ] || continue
    [ -x "$f" ] || bad "$f no es ejecutable"
done
ok "permisos de $BIN revisados"

# ---------------------------------------------------------------- XML
if command -v xmllint >/dev/null 2>&1; then
    for f in "$CONF/labwc/rc.xml" "$CONF/labwc/menu.xml"; do
        xmllint --noout "$f" 2>/dev/null && ok "XML $f" || bad "XML inválido: $f"
    done
else
    skip "xmllint no instalado: se omite la validación de XML (instala: libxml2)"
    SKIPPED=$((SKIPPED+1))
fi

# ---------------------------------------------------------------- JSONC / JSON
if command -v jq >/dev/null 2>&1; then
    for f in "$CONF/waybar/config.jsonc" "$CONF/fastfetch/config.jsonc"; do
        sed 's|^[[:space:]]*//.*$||' "$f" | jq -e . >/dev/null 2>&1 && ok "JSON $f" || bad "JSON inválido: $f"
    done
    for f in "$CONF/nvim/lazyvim.json" "$CONF/nvim/lazy-lock.json"; do
        jq -e . "$f" >/dev/null 2>&1 && ok "JSON $f" || bad "JSON inválido: $f"
    done
else
    skip "jq no instalado: se omite la validación de JSON (instala: jq)"
    SKIPPED=$((SKIPPED+1))
fi

# ---------------------------------------------------------------- Lua de Neovim
if command -v luajit >/dev/null 2>&1; then
    lua_bad=0
    while IFS= read -r -d '' f; do
        luajit -bl "$f" >/dev/null 2>&1 || { bad "Lua inválido: $f"; lua_bad=1; }
    done < <(find "$CONF/nvim" -name '*.lua' -print0 | sort -z)
    [ "$lua_bad" = 0 ] && ok "sintaxis Lua de $CONF/nvim"
    # Variables globales inesperadas: un `local` olvidado solo falla al ejecutar.
    allowed=" vim require pairs ipairs type tostring tonumber pcall error assert select next string table math os io setmetatable getmetatable unpack print _G package jit "
    globals_bad=0
    while IFS= read -r -d '' f; do
        while read -r op name; do
            case "$allowed" in *" $name "*) ;; *) bad "$f usa la variable global «$name» ($op): ¿falta un local?"; globals_bad=1 ;; esac
        done < <(luajit -bl "$f" 2>/dev/null | sed -n 's/.*\b\(GGET\|GSET\)\b.*; "\(.*\)".*/\1 \2/p' | sort -u)
    done < <(find "$CONF/nvim" -name '*.lua' -print0 | sort -z)
    [ "$globals_bad" = 0 ] && ok "Lua sin variables globales inesperadas"
else
    skip "luajit no instalado: se omite la sintaxis Lua (instala: luajit)"
    SKIPPED=$((SKIPPED+1))
fi

# ---------------------------------------------------------------- CRLF
crlf=0
while IFS= read -r -d '' f; do
    grep -q $'\r' "$f" && { bad "$f tiene saltos de línea CRLF (dos2unix $f)"; crlf=1; }
done < <(find . -path ./.git -prune -o -type f \
    \( -name '*.sh' -o -name 'config.fish' -o -name 'rc.xml' -o -name 'menu.xml' \
       -o -name '*.json' -o -name '*.jsonc' -o -name '*.conf' -o -name '*.toml' \
       -o -name '*.ini' -o -name '*.css' -o -name '*.theme' \) -print0)
[ "$crlf" = 0 ] && ok "sin saltos de línea CRLF"

# ---------------------------------------------------------------- shebang / ejecutables
for f in *.sh ink scripts/*.sh "$BIN"/* "$CONF/labwc/autostart"; do
    [ -f "$f" ] || continue
    head -n1 "$f" | grep -q '^#!' || bad "$f no empieza con #! (shebang)"
done
for f in *.sh ink scripts/*.sh tests/*.sh herramientas/*.sh "$CONF/labwc/autostart"; do
    [ -f "$f" ] || continue
    [ -x "$f" ] || bad "$f no es ejecutable (chmod +x $f)"
done
ok "shebang y permisos de scripts revisados"

# ---------------------------------------------------------------- bin/ sin uso
for f in "$BIN"/*; do
    [ -f "$f" ] || continue
    n=$(basename "$f")
    grep -rIqw --exclude-dir=.git --exclude="$n" -- "$n" . || bad "$f no se usa en ningún sitio (atajo, barra, script o README)"
done
ok "scripts de bin con uso revisados"

# ---------------------------------------------------------------- atajos
rc=$CONF/labwc/rc.xml
if [ -f "$BIN/keys" ] && [ -f "$rc" ]; then
    while read -r k; do
        key=${k#Super+}
        grep -qiE "key=\"[A-Za-z-]*W-${key}\"" "$rc" || bad "keys menciona Super+$key y no está en rc.xml"
    done < <(grep -oE 'Super\+[A-Za-z0-9]{1,2}( |$)' "$BIN/keys" | tr -d ' ' | sort -u)
    for k in $(grep -oE '<keybind key="W-([A-Za-z]|F[0-9]{1,2})"' "$rc" | sed 's/.*W-//;s/"//'); do
        grep -qiE "Super\+([A-Za-z]+\+)*[A-Za-z/]*${k}([ /]|\$)" "$BIN/keys" || bad "rc.xml define W-${k} y keys no lo menciona"
    done
    while read -r k; do
        case $k in
            Left)  pat='Super\+Shift\+.*←' ;;
            Right) pat='Super\+Shift\+.*→' ;;
            *)     pat="Super\+Shift\+${k}([ /]|\$)|Super\+${k}.*Shift" ;;
        esac
        grep -qiE "$pat" "$BIN/keys" || bad "rc.xml define W-S-${k} y keys no lo menciona"
    done < <(grep -oE '<keybind key="W-S-[A-Za-z]+"' "$rc" | sed 's/.*W-S-//;s/"//')
    dups=$(grep -oE '<keybind key="[^"]+"' "$rc" | sed 's/.*key="//;s/"$//' | sort | uniq -d)
    [ -z "$dups" ] && ok "chuleta y atajos revisados (sin duplicados)" || bad "atajos duplicados en rc.xml: $(printf '%s ' $dups)"
    for c in $(grep -oE '<command>[^<]+' "$rc" | sed 's/<command>//' | awk '{print $1}' | sort -u); do
        case $c in
            sh|bash|foot|helium-browser|cliphist|makoctl|playerctl|systemctl|labwc|swaybg|wlr-randr) continue ;;
        esac
        [ -f "$BIN/$c" ] && [ ! -x "$BIN/$c" ] && bad "rc.xml usa $c pero $BIN/$c no es ejecutable"
    done
else
    skip "no hay keys/rc.xml: se omiten los atajos"
fi

# ---------------------------------------------------------------- paquetes usados
declare -A PKG_OF=(
    [foot]=foot [fuzzel]=fuzzel [waybar]=waybar [mako]=mako [makoctl]=mako [swaylock]=swaylock [swayidle]=swayidle
    [swaybg]=swaybg [wf-recorder]=wf-recorder [cliphist]=cliphist [wl-copy]=wl-clipboard [wl-paste]=wl-clipboard
    [grim]=grim [slurp]=slurp [brightnessctl]=brightnessctl [notify-send]=libnotify [wlsunset]=wlsunset
    [pactl]=libpulse [wpctl]=wireplumber [udiskie]=udiskie [wlr-randr]=wlr-randr [nmcli]=networkmanager
    [nmtui]=networkmanager [thunar]=thunar [playerctl]=playerctl [jq]=jq [wiremix]=wiremix [bluetui]=bluetui
    [fwupdmgr]=fwupd [wlrctl]=wlrctl [swappy]=swappy [zathura]=zathura [mpv]=mpv [imv]=imv [btop]=btop
    [fastfetch]=fastfetch [nvim]=neovim [rg]=ripgrep [fd]=fd [fzf]=fzf [eza]=eza [bat]=bat [zoxide]=zoxide
    [lazygit]=lazygit [node]=nodejs [npm]=npm [tree-sitter]=tree-sitter-cli [gcc]=gcc [make]=make
)
pkgmiss=0
for c in "${!PKG_OF[@]}"; do
    if grep -rIqw -- "$c" "$BIN" "$CONF/labwc" "$CONF/waybar" 2>/dev/null \
       && ! grep -rqw -- "${PKG_OF[$c]}" packages/*.txt; then
        bad "se usa «$c» pero ${PKG_OF[$c]} no está en packages/*.txt"; pkgmiss=1
    fi
done
[ "$pkgmiss" = 0 ] && ok "los programas usados están en packages/*.txt"

# ---------------------------------------------------------------- Neovim: dependencias y paleta
NVIM=$CONF/nvim
if [ -f nvim.sh ] && [ -f "$NVIM/lua/ink/deps.lua" ]; then
    sh_deps=$(grep -E '^DEPS=\(' nvim.sh | sed -E 's/^DEPS=\((.*)\)/\1/' | tr ' ' '\n' | sort)
    lua_deps=$(grep -oE '^\s*\{ "[a-z-]+",' "$NVIM/lua/ink/deps.lua" | grep -oE '"[a-z-]+"' | tr -d '"' | sort)
    [ -n "$sh_deps" ] && [ "$sh_deps" = "$lua_deps" ] && ok "nvim.sh y deps.lua piden las mismas herramientas" \
        || bad "las dependencias de nvim.sh y deps.lua difieren"
fi
if [ -f "$NVIM/lua/ink/palette.lua" ] && [ -f "$CONF/foot/foot.ini" ]; then
    from_foot=$(grep -cE '^(regular|bright)[0-7]=' "$CONF/foot/foot.ini")
    foot_hex=$( { grep -E '^regular[0-7]=' "$CONF/foot/foot.ini" | sort; grep -E '^bright[0-7]=' "$CONF/foot/foot.ini" | sort; } \
        | sed -E 's/^[a-z]+[0-7]=//' | tr 'A-F' 'a-f')
    pal_hex=$(sed -n '/^M.ansi = {/,/^}/p' "$NVIM/lua/ink/palette.lua" | grep -oE '#[0-9a-fA-F]{6}' | tr -d '#' | tr 'A-F' 'a-f')
    if [ "$from_foot" -eq 16 ] && [ "$foot_hex" = "$pal_hex" ]; then
        ok "paleta ANSI de Neovim = foot.ini"
    else
        bad "la paleta ANSI de palette.lua difiere de $CONF/foot/foot.ini"
    fi
    foot_bg=$(sed -n 's/^background=//p' "$CONF/foot/foot.ini" | head -n1 | tr 'A-F' 'a-f')
    pal_bg=$(sed -n 's/^  bg = "#\([0-9a-fA-F]\{6\}\)".*/\1/p' "$NVIM/lua/ink/palette.lua" | head -n1 | tr 'A-F' 'a-f')
    if [ -n "$foot_bg" ] && [ "$foot_bg" = "$pal_bg" ]; then
        ok "fondo de Neovim = foot.ini"
    else
        bad "el fondo de palette.lua («$pal_bg») difiere del de foot.ini («$foot_bg»)"
    fi
fi

# ---------------------------------------------------------------- Wine
wine_bad=$(grep -nE '^[^#]*\btricks\b' 6-wine.sh | grep -wE 'gdiplus|riched20|wininet' || true)
[ -z "$wine_bad" ] && ok "6-wine.sh: sin gdiplus/riched20/wininet por defecto" \
    || bad "6-wine.sh instala DLL conflictivas por defecto: $wine_bad"
if grep -nE '^[^#]*WINEDEBUG=-all' 6-wine.sh "$BIN/ink-wine" | grep . >/dev/null; then
    bad "WINEDEBUG=-all oculta los errores de Wine (usa fixme-all)"
else
    ok "Wine muestra los errores (sin WINEDEBUG=-all)"
fi
wt_bad=0
grep -q 'ShowCrashDialog' 6-wine.sh || { bad "6-wine.sh: falta desactivar el diálogo de fallos de winedbg"; wt_bad=1; }
grep -q 'FontSmoothingType' 6-wine.sh || { bad "6-wine.sh: falta el suavizado ClearType"; wt_bad=1; }
grep -q 'xwaylandPersistence' "$CONF/labwc/rc.xml" || { bad "rc.xml: falta xwaylandPersistence"; wt_bad=1; }
grep -q 'DISPLAY' "$CONF/labwc/autostart" || { bad "autostart: DISPLAY debe pasarse a D-Bus/systemd"; wt_bad=1; }
grep -q 'INK_WINE_DXVK:-1' 6-wine.sh && ! grep -q 'INK_WINE_DXVK:-0' 6-wine.sh \
    || { bad "6-wine.sh: DXVK debe instalarse por defecto (INK_WINE_DXVK:-1)"; wt_bad=1; }
grep -q 'game-devices-udev' 6-wine.sh || { bad "6-wine.sh: faltan las reglas udev de mandos"; wt_bad=1; }
grep -q 'INK_WINE_INPUT_FIX:-1' 6-wine.sh && grep -q 'fix_input_overrides' 6-wine.sh \
    || { bad "6-wine.sh: falta reparar los overrides dinput/xinput"; wt_bad=1; }
grep -q 'gamemode' 6-wine.sh && grep -q 'gamescope' 6-wine.sh || { bad "6-wine.sh: faltan gamemode/gamescope"; wt_bad=1; }
grep -qE 'gamemode.*gamescope' lib/comun.sh || { bad "lib/comun.sh: keep_pkgs debe proteger gamemode/gamescope"; wt_bad=1; }
for sub in new tweaks dpi dark light grab desktop pad; do
    grep -qE "^  (.*\|)?${sub}(\|.*)?\)" "$BIN/ink-wine" || { bad "ink-wine: falta el subcomando «$sub»"; wt_bad=1; }
done
[ "$wt_bad" = 0 ] && ok "Wine: prefijo, XWayland persistente y subcomandos de ink-wine"

# ink-wine con wine/gamescope simulados: argumentos y registro
if [ -x "$BIN/ink-wine" ]; then
    wk=$(mktemp -d); mkdir -p "$wk/bin" "$wk/home/pfx"; : > "$wk/home/pfx/system.reg"
    printf '#!/bin/sh\nprintf "OVR=${WINEDLLOVERRIDES:-}|%%s\\n" "$*" >> "$WINE_LOG"\n' > "$wk/bin/wine"
    printf '#!/bin/sh\nprintf "gamescope %%s\\n" "$*" >> "$WINE_LOG"\n' > "$wk/bin/gamescope"
    printf '#!/bin/sh\nexit 0\n' > "$wk/bin/wineserver"
    chmod +x "$wk/bin/wine" "$wk/bin/wineserver" "$wk/bin/gamescope"
    inkwine() { PATH="$wk/bin:$PATH" HOME="$wk/home" WINE_LOG="$wk/log" INK_WINEPREFIX="$wk/home/pfx" "$BIN/ink-wine" "$@"; }
    if inkwine dark >/dev/null 2>&1 && grep -q 'Colors.*Window.*21 21 21' "$wk/log" \
       && inkwine light >/dev/null 2>&1 && grep -q 'Colors.*Window.*255 255 255' "$wk/log" \
       && inkwine tweaks >/dev/null 2>&1 && grep -q 'ShowCrashDialog' "$wk/log" \
       && inkwine dpi 144 >/dev/null 2>&1 && grep -q 'LogPixels.*144' "$wk/log" \
       && ! inkwine dpi abc >/dev/null 2>&1 && ! inkwine dpi 9999 >/dev/null 2>&1 \
       && inkwine grab on >/dev/null 2>&1 && grep -q 'GrabFullscreen.*Y' "$wk/log"; then
        ok "ink-wine: dark/light/dpi/grab/tweaks escriben el registro y validan la entrada"
    else
        bad "ink-wine: la prueba con wine simulado falló"
    fi
    : > "$wk/juego.exe"; : > "$wk/log"
    if INK_GAMESCOPE=1 inkwine "$wk/juego.exe" >/dev/null 2>&1 && grep -q '^gamescope -f -- ' "$wk/log"; then
        ok "ink-wine: gamescope envuelve el comando"
    else
        bad "ink-wine: la prueba de gamescope falló"
    fi
    rm -rf "$wk"
else
    skip "ink-wine no ejecutable: se omite la prueba de Wine"
fi

# ---------------------------------------------------------------- optimización / privacidad
op_bad=0
io_rules=$(mktemp)
awk '/60-ink-ioschedulers.rules/ {f=1; next} f && /^CONF$/ {exit} f' 2-optimize.sh > "$io_rules"
[ -s "$io_rules" ] || { bad "2-optimize.sh: falta la regla udev de planificadores de E/S"; op_bad=1; }
grep -qE 'ATTR\{queue/scheduler\}="(none|mq-deadline|bfq)"' "$io_rules" || { bad "2-optimize.sh: la regla de E/S no fija planificador"; op_bad=1; }
grep -q 'DEVTYPE}=="disk"' "$io_rules" || { bad "2-optimize.sh: la regla de E/S debe limitarse a discos enteros"; op_bad=1; }
if udevadm verify --help >/dev/null 2>&1; then
    uv=$(udevadm verify --no-style "$io_rules" 2>&1); rc=$?
    if [ "$rc" != 0 ] && ! grep -qiE 'unrecogni[sz]ed|invalid option|unknown option' <<<"$uv"; then
        bad "2-optimize.sh: «udevadm verify» rechaza la regla de E/S"; op_bad=1; fi
fi
rm -f "$io_rules"
db=$(sed -n 's/^vm.dirty_bytes *= *\([0-9]*\).*/\1/p' 2-optimize.sh | head -n1)
dbg=$(sed -n 's/^vm.dirty_background_bytes *= *\([0-9]*\).*/\1/p' 2-optimize.sh | head -n1)
if [ -z "$db" ] || [ -z "$dbg" ] || [ "$dbg" -ge "$db" ]; then
    bad "2-optimize.sh: dirty_bytes y dirty_background_bytes deben existir y el de fondo ser menor"; op_bad=1; fi
for k in $(sed -n 's/^\(vm\.[a-z_]*\) *=.*/\1/p' 2-optimize.sh | sort -u); do
    [ -d /proc/sys/vm ] && [ ! -e "/proc/sys/${k//.//}" ] && { bad "2-optimize.sh: la clave sysctl $k no existe en este kernel"; op_bad=1; }
done
grep -q '^MESA_SHADER_CACHE_MAX_SIZE=' "$CONF/labwc/environment" || { bad "environment: falta MESA_SHADER_CACHE_MAX_SIZE"; op_bad=1; }
for m in cramfs freevxfs jffs2 ax25 netrom rose; do
    grep -q "^install $m /usr/bin/false" 3-privacy.sh || { bad "3-privacy.sh: falta bloquear $m"; op_bad=1; }
done
grep -qE '^install (udf|hfsplus|hfs|squashfs|vfat|exfat|ntfs3?) ' 3-privacy.sh \
    && { bad "3-privacy.sh: no bloquees sistemas de archivos de discos externos"; op_bad=1; }
grep -q 'hw_report_security' "$BIN/ink-hw" && grep -q 'hw_report_security' "$BIN/ink-doctor" \
    || { bad "ink-hw e ink-doctor deben llamar a hw_report_security"; op_bad=1; }
[ "$op_bad" = 0 ] && ok "optimización y seguridad: udev, sysctl, módulos bloqueados y avisos de CPU/arranque"

# ---------------------------------------------------------------- librerías comunes
lib_bad=0
for fn in detect_bootloader hw_ucode_state hw_gpus hw_report_boot hw_report_hardware hw_report_security; do
    grep -q "^$fn()" lib/hwscan.sh || { bad "lib/hwscan.sh: falta $fn"; lib_bad=1; }
done
grep -q 'lib/comun.sh' lib/sistema.sh && grep -q 'lib/hwscan.sh' lib/sistema.sh \
    || { bad "lib/sistema.sh debe instalar lib/comun.sh y lib/hwscan.sh en /usr/local/lib/ink"; lib_bad=1; }
grep -q 'hwscan.sh' "$BIN/ink-hw" || { bad "ink-hw debe encontrar hwscan.sh"; lib_bad=1; }
grep -q 'comun.sh' "$BIN/ink-clean" || { bad "ink-clean debe encontrar comun.sh"; lib_bad=1; }
[ "$lib_bad" = 0 ] && ok "librerías compartidas (comun/common/hwscan) coherentes"

# ---------------------------------------------------------------- hwscan contra /sys simulado
hw_fixture() {   # hw_fixture DIR ESCENARIO
    local fx=$1 sc=$2 S P R d
    S=$fx/sys; P=$fx/proc; R=$fx/root
    mkdir -p "$S/class/dmi/id" "$P" "$R/etc" "$R/boot" "$R/usr/lib/modules/6.12.1-arch1-1"
    printf 'linux\n' > "$R/usr/lib/modules/6.12.1-arch1-1/pkgbase"
    pci() { d=$S/bus/pci/devices/$1; mkdir -p "$d"; echo "$2" > "$d/class"; echo "$3" > "$d/vendor"; echo "$4" > "$d/device"
            if [ -n "${5:-}" ]; then mkdir -p "$fx/drv/$5"; ln -s "$fx/drv/$5" "$d/driver"; fi
            if [ -n "${6:-}" ]; then echo "$6" > "$d/boot_vga"; fi; return 0; }
    case $sc in
      laptop-limine)
        mkdir -p "$S/firmware/efi/efivars" "$R/efi/EFI/BOOT"
        printf '\x07\x00\x00\x00\x01' > "$S/firmware/efi/efivars/SecureBoot-8be4df61-93ca-11d2-aa0d-00e098032b8c"
        printf '\x07\x00\x00\x00\x00' > "$S/firmware/efi/efivars/SetupMode-8be4df61-93ca-11d2-aa0d-00e098032b8c"
        printf 'xx Limine yy' > "$R/efi/EFI/BOOT/BOOTX64.EFI"; : > "$R/efi/limine.conf"
        printf 'HOOKS=(base udev autodetect microcode modconf kms block filesystems fsck)\n' > "$R/etc/mkinitcpio.conf"
        printf 'vendor_id\t: GenuineIntel\nmodel name\t: Intel i7\nprocessor\t: 0\n' > "$P/cpuinfo"
        pci 0000:00:02.0 0x030000 0x8086 0x9a49 i915 1; pci 0000:01:00.0 0x030200 0x10de 0x2560 nvidia 0
        pci 0000:00:1f.3 0x040100 0x8086 0xa0c8 snd_hda_intel; pci 0000:00:14.3 0x028000 0x8086 0xa0f0
        mkdir -p "$S/class/power_supply/BAT0"; echo Battery > "$S/class/power_supply/BAT0/type"
        : > "$S/class/power_supply/BAT0/charge_control_end_threshold"; echo 10 > "$S/class/dmi/id/chassis_type"
        printf 'BootCurrent: 0001\nBoot0001* Arch\tHD(1,GPT,x)/File(\\EFI\\BOOT\\BOOTX64.EFI)\nBoot0002* Windows Boot Manager\tHD(1,GPT,x)/File(\\EFI\\Microsoft\\Boot\\bootmgfw.efi)\n' > "$fx/efi.out" ;;
      desktop-grub)
        mkdir -p "$S/firmware/efi" "$R/efi/EFI/arch" "$R/boot/grub"
        : > "$R/efi/EFI/arch/grubx64.efi"; echo 'menuentry "Arch" { initrd /initramfs-linux.img }' > "$R/boot/grub/grub.cfg"
        printf 'HOOKS=(base udev autodetect modconf block filesystems fsck)\n' > "$R/etc/mkinitcpio.conf"
        printf 'vendor_id\t: AuthenticAMD\nmodel name\t: AMD Ryzen\nprocessor\t: 0\n' > "$P/cpuinfo"
        pci 0000:06:00.0 0x030000 0x1002 0x73bf amdgpu 1; echo 3 > "$S/class/dmi/id/chassis_type"
        printf 'BootCurrent: 0000\nBoot0000* Arch\tHD(1,GPT,x)/File(\\EFI\\arch\\grubx64.efi)\n' > "$fx/efi.out" ;;
      bios-pascal)
        printf 'vendor_id\t: GenuineIntel\nmodel name\t: Intel i5\nprocessor\t: 0\n' > "$P/cpuinfo"
        pci 0000:01:00.0 0x030000 0x10de 0x1c03 "" 1; echo 3 > "$S/class/dmi/id/chassis_type" ;;
    esac
}
hw_run() {
    local fx=$1 pk=$2; shift 2
    INK_HW_NOCMD=1 INK_HW_PKGS="$pk" INK_SYSFS=$fx/sys INK_PROCFS=$fx/proc INK_ROOT=$fx/root \
    INK_EFIBOOTMGR_OUT=$fx/efi.out INK_KLOG=$fx/klog bash -c 'set -euo pipefail; source lib/hwscan.sh; "$@"' _ "$@" 2>&1
}
hw_bad=0
hwt() { [ "$2" = "$3" ] || { bad "hwscan: $1 (esperaba «$2», salió «$3»)"; hw_bad=1; }; }
hx=$(mktemp -d); : > "$hx/klog"
hw_fixture "$hx" laptop-limine
env_a=$(hw_run "$hx" "intel-ucode mkinitcpio vulkan-intel" hw_env)
hwt "laptop: UEFI"                          FIRMWARE=uefi   "$(grep ^FIRMWARE= <<<"$env_a")"
hwt "laptop: Secure Boot activo"            SECUREBOOT=on   "$(grep ^SECUREBOOT= <<<"$env_a")"
hwt "laptop: Limine por contenido"          BOOTLOADER=limine "$(grep ^BOOTLOADER= <<<"$env_a")"
hwt "laptop: gráfica híbrida"               GPU_HYBRID=1    "$(grep ^GPU_HYBRID= <<<"$env_a")"
hwt "laptop: GPU intel+nvidia"              "GPU_KINDS=intel nvidia" "$(grep ^GPU_KINDS= <<<"$env_a")"
hwt "laptop: detectado como portátil"       LAPTOP=1        "$(grep ^LAPTOP= <<<"$env_a")"
hwt "laptop: microcódigo por el hook"       UCODE_STATE=configurado "$(grep ^UCODE_STATE= <<<"$env_a")"
hwt "laptop: initramfs"                     INITRAMFS=mkinitcpio "$(grep ^INITRAMFS= <<<"$env_a")"
hwt "laptop: batería con límite de carga"   1 "$(hw_run "$hx" "" hw_charge_limit)"
hwt "NVIDIA 0x2560 → Turing+"  turing+ "$(hw_run "$hx" "" hw_nvidia_family 0x2560)"
hwt "NVIDIA 0x1c03 → Pascal"   pascal  "$(hw_run "$hx" "" hw_nvidia_family 0x1c03)"
hwt "NVIDIA 0x1380 → Maxwell"  maxwell "$(hw_run "$hx" "" hw_nvidia_family 0x1380)"
grep -q '580xx' <<<"$(hw_run "$hx" "" hw_nvidia_hint pascal)" \
    || { bad "hwscan: Pascal debe remitir a nvidia-580xx"; hw_bad=1; }
echo "root=/dev/sda2 rw mitigations=off quiet" > "$hx/proc/cmdline"
grep -q '! mitigations=off' <<<"$(hw_run "$hx" "" hw_report_security)" \
    || { bad "hwscan: mitigations=off debe avisar"; hw_bad=1; }
rm -rf "$hx"

hx=$(mktemp -d); : > "$hx/klog"
hw_fixture "$hx" desktop-grub
env_b=$(hw_run "$hx" "amd-ucode grub mkinitcpio" hw_env)
hwt "sobremesa: GRUB por la ruta"    BOOTLOADER=grub "$(grep ^BOOTLOADER= <<<"$env_b")"
hwt "sobremesa: no es portátil"      LAPTOP=0        "$(grep ^LAPTOP= <<<"$env_b")"
hwt "sobremesa: CPU AMD"             CPU_VENDOR=amd  "$(grep ^CPU_VENDOR= <<<"$env_b")"
hwt "sobremesa: microcódigo sin enlazar" UCODE_STATE=falta "$(grep ^UCODE_STATE= <<<"$env_b")"
echo 'menuentry "Arch" { initrd /amd-ucode.img /initramfs-linux.img }' > "$hx/root/boot/grub/grub.cfg"
hwt "sobremesa: microcódigo en grub.cfg" configurado "$(hw_run "$hx" "amd-ucode grub" hw_ucode_state | cut -d'|' -f1)"
rep=$(hw_run "$hx" "grub amd-ucode mkinitcpio" hw_report_boot)
grep -q 'Gestor de arranque en uso: grub' <<<"$rep" || { bad "hwscan: el informe de arranque no muestra el gestor"; hw_bad=1; }
rm -rf "$hx"

hx=$(mktemp -d); : > "$hx/klog"
hw_fixture "$hx" bios-pascal
env_c=$(hw_run "$hx" "intel-ucode" hw_env)
hwt "BIOS: modo legacy"            FIRMWARE=bios "$(grep ^FIRMWARE= <<<"$env_c")"
hwt "BIOS: sin ESP"                ESP=          "$(grep ^ESP= <<<"$env_c")"
hwt "NVIDIA sin driver detectada"  nvidia          "$(hw_run "$hx" "" hw_gpu_kinds)"
grep -q 'sin driver' <<<"$(hw_run "$hx" "" hw_report_hardware)" || { bad "hwscan: una NVIDIA sin driver debe avisar"; hw_bad=1; }
rm -rf "$hx"
[ "$hw_bad" = 0 ] && ok "hwscan: UEFI/BIOS, gestor en uso, microcódigo, GPU híbrida/NVIDIA y portátil"

# ---------------------------------------------------------------- AUR: aviso para el escritorio
aur_bad=0
grep -q 'aur_desde_escritorio' lib/comun.sh || { bad "lib/comun.sh: falta aur_desde_escritorio"; aur_bad=1; }
grep -q 'aur_desde_escritorio' lib/paquetes.sh || { bad "lib/paquetes.sh: no avisa de volver al escritorio si falla paru"; aur_bad=1; }
grep -q 'aur.archlinux.org/paru.git' lib/paquetes.sh || { bad "lib/paquetes.sh: paru debe compilarse desde el AUR (no paru-bin)"; aur_bad=1; }
grep -q 'yay_funciona' lib/paquetes.sh || { bad "lib/paquetes.sh: no aprovecha yay si ya está instalado"; aur_bad=1; }
grep -q 'ask=4' lib/paquetes.sh || { bad "lib/paquetes.sh: falta resolver el conflicto wine → wine-staging"; aur_bad=1; }
grep -q 'requerir_aur' lib/comun.sh || { bad "lib/comun.sh: falta requerir_aur"; aur_bad=1; }
grep -q 'requerir_aur' 5-snapshots.sh || { bad "5-snapshots.sh: no avisa si falta AUR en el ISO"; aur_bad=1; }
# paru v2 no acepta las opciones --answer* de yay: las rechaza antes de
# descargar, así que el instalador parecía no poder bajar helium-browser-bin
# mientras «paru -S helium-browser-bin» a mano funcionaba.
if grep -rInE --include='*.sh' --include='*.md' --exclude-dir=.git \
       --exclude=check.sh --exclude=regressions.sh \
       -- '--answerclean|--answerdiff|--answeredit|--answerupgrade' . >/dev/null; then
    bad "opciones --answer* de yay usadas con paru: paru v2 las rechaza y aborta la descarga"
    aur_bad=1
fi
grep -qF 'local -a flags=(--needed --noconfirm)' lib/paquetes.sh \
    || { bad "lib/paquetes.sh: faltan las opciones comunes --needed --noconfirm para AUR"; aur_bad=1; }
grep -qF 'for intento in 1 2' lib/paquetes.sh \
    || { bad "lib/paquetes.sh: falta reintentar los paquetes AUR que fallan una vez"; aur_bad=1; }
grep -qF 'fallidos+=("$pkg")' lib/paquetes.sh \
    || { bad "lib/paquetes.sh: un paquete AUR que falla no se informa al final"; aur_bad=1; }
[ "$aur_bad" = 0 ] && ok "AUR: aviso en el ISO, flags válidos para paru/yay y reintente por paquete"

# ---------------------------------------------------------------- guardias de regresión
guard_bad=0
grep -qE '^[^#]*PCIE_ASPM_ON_BAT=powersupersave' 2-optimize.sh && { bad "2-optimize.sh: powersupersave por defecto"; guard_bad=1; }
grep -qE '^[^#]*ethernet\.cloned-mac-address' 3-privacy.sh && { bad "3-privacy.sh: MAC aleatoria en Ethernet"; guard_bad=1; }
grep -q 'ufw limit' 3-privacy.sh || { bad "3-privacy.sh: el firewall debe permitir SSH si sshd está activo"; guard_bad=1; }
grep -q 'fwupd' 2-optimize.sh && grep -rqw 'fwupd' packages/*.txt || { bad "fwupd debe instalarse y activar su refresco"; guard_bad=1; }
grep -q 'logind.conf.d' 2-optimize.sh || { bad "2-optimize.sh: falta la configuración de tapa/botón"; guard_bad=1; }
grep -q 'dconf.ini' lib/sistema.sh || { bad "system/dconf.ini no se aplica en lib/sistema.sh"; guard_bad=1; }
grep -q 'pacman -Rns --print' 4-cleanup.sh && { bad "4-cleanup.sh: «pacman -Rns --print» es inválido"; guard_bad=1; }
grep -q 'pgrep -x gamepad-awake' "$BIN/ink-doctor" || { bad "ink-doctor: el pgrep de gamepad-awake no coincide"; guard_bad=1; }
grep -q 'SSH_CONNECTION' "$BIN/idle-suspend" && grep -q 'grep -vE' "$BIN/idle-suspend" || { bad "idle-suspend: el display local cuenta como sesión remota"; guard_bad=1; }
grep -q 'font-feature-settings: "tnum 1, lnum 1";' "$CONF/waybar/style.css" || { bad "waybar: font-feature-settings mal escrita"; guard_bad=1; }
grep -rqw 'mangohud' packages/*.txt && grep -rqw 'lib32-mangohud' packages/*.txt || { bad "faltan mangohud o lib32-mangohud"; guard_bad=1; }
grep -q 'hflags+=(--noconfirm)' 5-snapshots.sh || { bad "5-snapshots.sh: el helper AUR se cuelga con INK_YES=1"; guard_bad=1; }
grep -q 'catalogo-winetricks' 6-wine.sh && grep -q 'trap restore_mime EXIT' 6-wine.sh || { bad "6-wine.sh: falta restaurar mimeapps.list al salir"; guard_bad=1; }
! grep -q 'string sub -l 80' "$CONF/fish/config.fish" || { bad "fish: la notificación de comando lento muestra argumentos"; guard_bad=1; }
grep -q 'gamemode systemd-journal' lib/sistema.sh || { bad "crear_usuario: falta añadir el usuario a systemd-journal"; guard_bad=1; }
grep -rqE '(HOME/|~/)(Desktop|Downloads|Templates|Public|Documents|Music|Pictures|Videos)' \
    "$BIN"/shot "$BIN"/rec "$BIN"/wallpaper "$CONF"/swappy/config "$CONF"/yazi/keymap.toml \
    && { bad "XDG: rutas fantasma en inglés (usa las de user-dirs.dirs)"; guard_bad=1; }
grep -q 'FACTORY=fdfdfd' "$BIN/ink-theme" || { bad "ink-theme: el acento de fábrica debe ser la tinta fdfdfd"; guard_bad=1; }
grep -q "printf 'fdfdfd" lib/dotfiles.sh || { bad "lib/dotfiles.sh: el estado inicial debe sembrar la tinta fdfdfd"; guard_bad=1; }
grep -q '<name>Ink</name>' "$CONF/labwc/rc.xml" || { bad "labwc: el tema de fábrica debe ser Ink"; guard_bad=1; }
# Sin fondos incluidos: el estado inicial no debe apuntar a una imagen del repo y el lienzo liso
# de swaybg/swaylock debe ser coherente con el cromo nocturno Y2K.
grep -qE 'backgrounds/.*\.(png|jpe?g|webp)' lib/dotfiles.sh && \
    { bad "lib/dotfiles.sh: no se debe sembrar un fondo incluido (la carpeta va vacía)"; guard_bad=1; }
grep -q 'ink\.png' "$BIN/wallpaper" && \
    { bad "wallpaper: queda una referencia al fondo ink.png ya eliminado"; guard_bad=1; }
grep -q 'swaybg -c 0b1020' "$BIN/wallpaper" || \
    { bad "wallpaper: el lienzo liso debe ser el cromo nocturno 0b1020"; guard_bad=1; }
grep -q '^color=0b1020' "$CONF/swaylock/config" || \
    { bad "swaylock: el lienzo no coincide con el cromo nocturno 0b1020"; guard_bad=1; }
[ "$guard_bad" = 0 ] && ok "guardias de regresión (TLP, MAC, firewall, fwupd, logind, Wine, fish, journal, XDG, Y2K y tema)"

# ---------------------------------------------------------------- menú Ink y DNS rápido
menu_bad=0
for cmd in ink-dns ink-net ink-journal ink-dotfiles; do
    grep -qw -- "$cmd" "$BIN/ink-menu" || { bad "ink-menu no ofrece «$cmd»"; menu_bad=1; }
done
grep -q 'ink-dns' "$CONF/labwc/menu.xml" || { bad "menu.xml no ofrece «Cambiar DNS»"; menu_bad=1; }
grep -q '20-ink-dns.conf' "$BIN/ink-dns" || { bad "ink-dns debe usar su propio drop-in 20-ink-dns.conf"; menu_bad=1; }
grep -q 'INK_DNS_CONF_DIR' "$BIN/ink-dns" || { bad "ink-dns falta el gancho de pruebas INK_DNS_CONF_DIR"; menu_bad=1; }
grep -q 'systemctl restart systemd-resolved' "$BIN/ink-dns" || { bad "ink-dns no recarga systemd-resolved al aplicar"; menu_bad=1; }
grep -q 'sudo rm -f -- "$DROPIN"' "$BIN/ink-dns" || { bad "«auto» debe quitar solo el drop-in de ink-dns, no borrar 10-privacy.conf"; menu_bad=1; }
if grep -qE '\beval\b' "$BIN/ink-dns"; then bad "ink-dns no debe evaluar texto del usuario con eval"; menu_bad=1; fi
for cmd in ink-dns ink-net ink-journal ink-dotfiles; do
    grep -q -- "$cmd" README.md || { bad "README.md no documenta «$cmd»"; menu_bad=1; }
done
[ "$menu_bad" = 0 ] && ok "menú Ink: DNS rápido, estado de red, journal y dotfiles documentados y conectados"

# ---------------------------------------------------------------- entrada única (ink) y alias
cli_bad=0
commands_txt=$(./ink commands 2>/dev/null || true)
for cmd in install dotfiles packages postinstall optimize privacy cleanup snapshots wine \
           dns net doctor journal check verify nvim; do
    grep -qE "^[[:space:]]+$cmd\)" ink || { bad "ink no ofrece el comando «$cmd»"; cli_bad=1; }
    grep -qw -- "$cmd" <<<"$commands_txt" || { bad "ink commands no documenta «$cmd»"; cli_bad=1; }
done
for par in optimize:2-optimize privacy:3-privacy cleanup:4-cleanup snapshots:5-snapshots wine:6-wine; do
    alias_=${par%%:*}; original=${par#*:}
    [ -x "scripts/$alias_.sh" ] || { bad "scripts/$alias_.sh falta o no es ejecutable"; cli_bad=1; }
    grep -qF -- "/$original.sh" "scripts/$alias_.sh" \
        || { bad "scripts/$alias_.sh no llama a $original.sh"; cli_bad=1; }
done
for alias_ in optimize privacy snapshots wine; do
    grep -qF -- "scripts/$alias_.sh" postinstall.sh \
        || { bad "postinstall.sh no usa el alias scripts/$alias_.sh"; cli_bad=1; }
done
grep -qF -- 'optimize|optimizar' postinstall.sh || { bad "postinstall.sh no acepta nombres legibles"; cli_bad=1; }
grep -qF -- './ink' README.md || { bad "README.md no presenta ./ink como entrada única"; cli_bad=1; }
grep -qF -- 'scripts/optimize.sh' README.md || { bad "README.md no documenta los alias de scripts/"; cli_bad=1; }
[ "$cli_bad" = 0 ] && ok "ink: entrada única, alias semánticos y postinstall con nombres legibles"

# ---------------------------------------------------------------- dotfiles en HOME temporal
tmp=$(mktemp -d)
if ( BASE=$ROOT; source lib/comun.sh; source lib/dotfiles.sh; desplegar_dotfiles "$tmp" "$(id -un)" ) >"$tmp/.log" 2>&1; then
    ok "los dotfiles se despliegan en un HOME vacío"
    diff_n=0
    while IFS= read -r -d '' f; do
        rel=${f#./}
        cmp -s "$HOME_DIR/$rel" "$tmp/$rel" || { bad "instalado distinto o ausente: $rel"; diff_n=1; }
        [ -x "$HOME_DIR/$rel" ] && [ ! -x "$tmp/$rel" ] && { bad "se perdió el permiso de ejecución: $rel"; diff_n=1; }
    done < <(cd "$HOME_DIR" && find .config .local -type f -print0)
    [ "$diff_n" = 0 ] && ok "todos los dotfiles instalados son idénticos"
    grep -q '^PATH=\$HOME/\.local/bin:' "$CONF/labwc/environment" \
        || bad "environment: ~/.local/bin no va primero en el PATH de la sesión"
    ls -d "$tmp"/.ink-backup-* >/dev/null 2>&1 && bad "se respaldó algo en un HOME vacío"
else
    bad "el despliegue de dotfiles falló:
$(sed 's/^/    /' "$tmp/.log")"
fi
rm -rf "$tmp"

# ---------------------------------------------------------------- lib/dotfiles.sh: enlaces, simulación y restauración
tmp=$(mktemp -d)
mkdir -p "$tmp/.config" "$tmp/real-mako"
echo "REAL" > "$tmp/real-mako/config"
ln -s "$tmp/real-mako" "$tmp/.config/mako"
if ( BASE=$ROOT; source lib/comun.sh; source lib/dotfiles.sh; desplegar_dotfiles "$tmp" "$(id -un)" ) >"$tmp/.log" 2>&1 \
   && [ ! -L "$tmp/.config/mako" ] && [ "$(cat "$tmp/real-mako/config")" = REAL ]; then
    ok "lib/dotfiles.sh no escribe a través de enlaces simbólicos"
else
    bad "lib/dotfiles.sh siguió un enlace simbólico en ~/.config:
$(sed 's/^/    /' "$tmp/.log")"
fi
rm -rf "$tmp"

tmp=$(mktemp -d)
if ( BASE=$ROOT; source lib/comun.sh; source lib/dotfiles.sh; INK_DRY_RUN=1; desplegar_dotfiles "$tmp" "$(id -un)" ) >/dev/null 2>&1 \
   && [ -z "$(find "$tmp" -mindepth 1 -print -quit)" ]; then
    ok "lib/dotfiles.sh --dry-run no crea archivos"
else
    bad "lib/dotfiles.sh --dry-run modificó un HOME temporal"
fi
rm -rf "$tmp"

# ---------------------------------------------------------------- dotfiles.sh independiente (despliegue y --restore)
if [ -x dotfiles.sh ]; then
    rt=$(mktemp -d); mkdir -p "$rt/.config/mako"; echo "MIO" > "$rt/.config/mako/config"
    if HOME="$rt" INK_YES=1 INK_NO_RELOAD=1 ./dotfiles.sh >/dev/null 2>&1 \
       && [ -f "$rt/.config/labwc/rc.xml" ] && [ -x "$rt/.local/bin/ink-doctor" ] \
       && [ "$(find "$rt" -maxdepth 1 -name '.ink-backup-*' | wc -l)" -ge 1 ]; then
        ok "dotfiles.sh despliega los dotfiles y respalda lo anterior"
    else
        bad "dotfiles.sh no desplegó o no respaldó lo anterior"
    fi
    if HOME="$rt" INK_YES=1 ./dotfiles.sh --restore >/dev/null 2>&1 \
       && [ "$(cat "$rt/.config/mako/config")" = MIO ] \
       && [ "$(find "$rt" -maxdepth 1 -name '.ink-backup-*' | wc -l)" -ge 2 ]; then
        ok "dotfiles.sh --restore devuelve lo respaldado y conserva lo que había"
    else
        bad "dotfiles.sh --restore no restauró bien"
    fi
    if HOME="$rt" ./dotfiles.sh --list >"$rt/.list" 2>&1 \
       && grep -q '\.ink-backup-' "$rt/.list" \
       && grep -q 'archivo(s)' "$rt/.list"; then
        ok "dotfiles.sh --list muestra las copias y su contenido"
    else
        bad "dotfiles.sh --list no muestra las copias disponibles"
    fi
    rm -rf "$rt"

    # Un enlace simbólico en ~/.config/mako no debe hacer que se escriba en el tema original.
    rt=$(mktemp -d); mkdir -p "$rt/.config" "$rt/real-mako"; echo "REAL" > "$rt/real-mako/config"
    ln -s "$rt/real-mako" "$rt/.config/mako"
    if HOME="$rt" INK_YES=1 INK_NO_RELOAD=1 ./dotfiles.sh >/dev/null 2>&1 \
       && [ ! -L "$rt/.config/mako" ] && [ "$(cat "$rt/real-mako/config")" = REAL ]; then
        ok "dotfiles.sh no escribe a través de enlaces simbólicos"
    else
        bad "dotfiles.sh siguió un enlace simbólico en ~/.config"
    fi
    rm -rf "$rt"

    # --dry-run no debe crear nada ni respaldar.
    rt=$(mktemp -d)
    if HOME="$rt" INK_NO_RELOAD=1 ./dotfiles.sh --dry-run >/dev/null 2>&1 \
       && [ -z "$(find "$rt" -mindepth 1 -print -quit)" ]; then
        ok "dotfiles.sh --dry-run no modifica el HOME"
    else
        bad "dotfiles.sh --dry-run modificó el HOME"
    fi
    rm -rf "$rt"
else
    skip "dotfiles.sh no ejecutable"
fi

# ---------------------------------------------------------------- Neovim: humo (si hay plugins)
if command -v nvim >/dev/null 2>&1; then
    lazy="${XDG_DATA_HOME:-$HOME/.local/share}/nvim/lazy/LazyVim"
    if [ -d "$lazy" ]; then
        tmpcfg=$(mktemp -d); mkdir -p "$tmpcfg/nvim"; cp -a "$NVIM/." "$tmpcfg/nvim/"
        if timeout 180 env XDG_CONFIG_HOME="$tmpcfg" nvim --headless "+luafile $ROOT/tests/smoke.lua" +qa >"$tmpcfg/out" 2>&1; then
            ok "prueba de humo de Neovim (tests/smoke.lua)"
        else
            bad "la prueba de humo de Neovim falló:
$(tail -n 15 "$tmpcfg/out" | sed 's/^/    /')"
        fi
        rm -rf "$tmpcfg"
    else
        skip "LazyVim no instalado en $lazy: se omite la prueba de humo de Neovim"
    fi
else
    skip "nvim no instalado: se omite la prueba de humo"
fi

# ---------------------------------------------------------------- regresiones concretas
if [ -x tests/regressions.sh ]; then
    bash tests/regressions.sh || fail=1
else
    skip "tests/regressions.sh no ejecutable"
fi

echo
if [ "${SKIPPED:-0}" -gt 0 ]; then
    printf '\e[33mAviso:\e[0m %s validación(es) omitida(s) por falta de dependencias.\n' "$SKIPPED"
    printf 'Para check completo instala: shellcheck jq python libxml2 fish luajit neovim\n'
fi
if [ "$fail" = 0 ]; then
    printf '\e[32mTodo bien.\e[0m\n'
else
    printf '\e[31mHay fallos.\e[0m\n'
fi
exit "$fail"
