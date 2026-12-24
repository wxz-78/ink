# Arch Linux + Ink

Instalador guiado (estilo `archinstall`) que reconstruye tu equipo actual:
Arch Linux en UEFI, btrfs con subvolúmenes y snapshots, zram, gestor de arranque a elegir (systemd-boot, GRUB o Limine),
`greetd` + `tuigreet` y la sesión **labwc** con el tema **Ink** (cromo nocturno
con aire Y2K sutil), sus scripts, Waybar, foot, fuzzel, mako, fish,
Neovim/LazyVim y el lector de PDF con Piper.

Todo está en español y está pensado para no improvisar: primero pregunta,
muestra un resumen y exige escribir palabras de confirmación antes de borrar
un disco.

---

## Por dónde empezar

No hace falta memorizar nombres de scripts: **`./ink` abre un menú** con todo
ordenado y opciones claras. Si ya sabes lo que quieres, los comandos directos
son igual de cortos:

```bash
./ink                       # menú: instalar, dotfiles, paquetes, ajustes, DNS…
./ink help                  # ayuda agrupada
./ink commands              # todos los comandos disponibles
./ink dotfiles dry-run      # ver qué cambiaría antes de aplicar dotfiles
./ink dns set cloudflare    # cambiar el DNS sin abrir menús
./ink check                 # auditar el proyecto sin tocar el sistema
```

Los scripts originales siguen en la raíz y funcionan igual; `scripts/` ofrece
alias con nombres legibles (`./scripts/privacy.sh dns` = `./3-privacy.sh dns`).

---

## Contenido

Proyecto unificado: instalador de Arch, escritorio **labwc Ink** y configuración
**Neovim/LazyVim Ink** en un solo árbol.

```
ink/
├── ink                         Entrada única: menú + comandos semánticos (lo recomendable)
├── install.sh                  Instalador guiado (menú: completo, dotfiles, paquetes, restaurar)
├── postinstall.sh              Encadena optimize, privacy, snapshots y wine (nombres o números)
├── dotfiles.sh                 Copia de dotfiles con --dry-run, --list y --restore
├── nvim.sh                     Instalador autónomo de Neovim (deps + config)
├── check.sh                    Auditoría del proyecto (sintaxis, configs, pruebas)
├── 2-optimize.sh               Original: memoria, disco, espejos, batería y arranque
├── 3-privacy.sh                Original: DNS privado, firewall y endurecimiento
├── 4-cleanup.sh                Original: limpieza de paquetes y caché de pacman
├── 5-snapshots.sh              Original: snapper + snap-pac y arranque desde snapshots
├── 6-wine.sh                   Original: Wine Staging + winetricks y prefijo listo
├── scripts/                    Alias legibles de los cinco scripts numerados
│   ├── optimize.sh → 2-optimize.sh
│   ├── privacy.sh → 3-privacy.sh
│   ├── cleanup.sh → 4-cleanup.sh
│   ├── snapshots.sh → 5-snapshots.sh
│   └── wine.sh → 6-wine.sh
├── lib/
│   ├── asistente.sh            Asistente rápido: preguntas, revisión y modo desatendido
│   ├── comun.sh                Utilidades compartidas: UI, preguntas, discos, GPU y helpers de paquetes
│   ├── paquetes.sh             Listas, multilib, paru y AUR (con aviso si es el ISO)
│   ├── sistema.sh              Particiones, montaje, chroot, arranque, servicios
│   ├── dotfiles.sh             Copia segura de dotfiles y estado de Ink
│   ├── chroot.sh               Configuración dentro del sistema nuevo
│   └── hwscan.sh               Detección de hardware, GPU y gestor de arranque
├── packages/
│   ├── base.txt                Paquetes de pacstrap
│   ├── sistema.txt             Audio, gráficos, fuentes y toolkits
│   ├── escritorio.txt          labwc, apps y utilidades de Ink
│   └── aur.txt                 helium, piper-tts, adwaita-qt6, phinger, wlrctl
├── system/                     Configuración de sistema
│   ├── greetd.toml             greetd + tuigreet + labwc
│   ├── zram-generator.conf     zram (mitad de RAM, máximo 4 GiB, zstd)
│   ├── NetworkManager/         DNS por systemd-resolved + privacidad Wi-Fi
│   ├── resolved.conf.d/        DNS privado (Quad9, DoT oportunista)
│   ├── sysctl.d/               Rendimiento, red y privacidad
│   ├── journald.conf.d/        Límite de 100 MiB para el journal
│   ├── logind.conf.d/          Tapa y botón de encendido
│   ├── modprobe.d/             Endurecimiento y sin watchdogs
│   ├── udev/rules.d/           Planificadores de E/S
│   ├── default/earlyoom        Ajustes de earlyoom
│   └── tlp.d/                  Ahorro de batería
├── dotfiles/home/              Todo lo que se copia a /home/USUARIO
│   ├── .config/                labwc, waybar, foot, fuzzel, mako, nvim, GTK…
│   ├── .local/bin/             Scripts de Ink (shot, rec, wallpaper, ink-theme…)
│   ├── .local/share/themes/    Ink
│   ├── .local/share/backgrounds/  vacía: añade aquí tus propias imágenes
│   ├── .local/share/applications/ Lanzadores propios
│   └── Voces/Piper/            Lector de PDF con Piper
├── tests/
│   ├── regressions.sh          Fallos concretos ya corregidos
│   └── smoke.lua               Prueba de humo del tema y LazyVim
├── herramientas/
│   └── verificar.sh            Verificación final tras el primer reinicio
├── stylua.toml / .editorconfig
└── README.md
```

No se copian: perfiles de navegador, `~/.cache`, `~/.wine`, `~/.npm`,
`~/.cargo`, `~/.local/state/opencode`, historiales de shell ni secretos.
Tampoco se copia `fish_variables`: fish conserva el estado de cada usuario.

---

## Requisitos

- Un equipo **UEFI** (no BIOS/CSM). El instalador usa GPT + el gestor de arranque que elijas.
- Internet por cable o Wi-Fi.
- Un disco que se pueda borrar entero (mínimo recomendado: 20 GB).
- Para el modo completo: arrancar el **ISO de Arch Linux** y ejecutar como root.
- Para los otros modos: un Arch Linux ya instalado.

> El instalador pregunta el gestor de arranque: **systemd-boot** (por defecto,
> el más simple), **GRUB** (el más compatible) o **Limine** (el de tu equipo
> actual, ligero). Los tres usan la misma ESP en `/boot` y generan entrada
> normal y fallback.

---

## Instalación completa (desde el ISO de Arch)

1. Arranca el ISO en UEFI y comprueba que hay Internet:

   ```bash
   iwctl            # Wi-Fi: station wlan0 connect "TU_RED"
   ping -c 3 archlinux.org
   ```

2. Monta el instalador (el ISO no lo trae; cópialo por USB, `scp`, etc.) y
   ejecuta:

   ```bash
   cd /ruta/a/ink
   sudo ./install.sh --full
   # o simplemente: sudo ./install.sh   y elige la opción 1
   ```

3. Sigue los tres pasos:

   - **Disco:** elige su número y escribe **BORRAR**.
   - **Cuenta:** usuario, hostname y contraseñas.
   - **Revisión:** btrfs, kernel, arranque, GPU, SMT, cifrado, zona, idioma y
     teclado ya vienen rellenos. Escribe un número para cambiar uno, o
     **INSTALAR** para empezar.

   Sin preguntas (para VM o pruebas):

   ```bash
   sudo INK_YES=1 INK_DISK=/dev/vda INK_CONFIRMAR_BORRADO=/dev/vda \
        INK_PASSWORD='cámbiala' ./install.sh --full
   ```

4. Al terminar: quita el USB, reinicia y entra con tu usuario.

> **Protecciones antes de borrar:** el instalador no acepta el disco desde el
> que arrancó el ISO ni el disco que contiene el sistema en ejecución. Si el
> disco elegido tiene particiones montadas, se detiene sin escribir nada; y si
> tiene menos de 20 GiB pide una confirmación extra. Primero se escribe
> `BORRAR` y después `INSTALAR`; nunca hay un borrado silencioso.

### Qué hace exactamente

- Borra el disco y crea GPT: ESP FAT32 de 1 GiB + raíz btrfs/ext4.
- (Opcional) cifra la raíz con **LUKS2** (`cryptsetup`): pide la passphrase dos veces, la usa solo para formatear/abrir y **nunca** la guarda en logs ni en `ink-installer.env`. Al arrancar se desbloquea con `sd-encrypt` (`rd.luks.name=UUID=cryptroot`).
- btrfs con subvolúmenes `@`, `@home`, `@root`, `@srv`, `@cache`, `@tmp`, `@log`
  y montajes `noatime,compress=zstd,ssd`.
- `/tmp` en tmpfs y swap solo por **zram** (`min(ram/2, 4096)`, zstd).
- Instala la base, el kernel elegido, microcódigo Intel/AMD y `base-devel`.
- Activa **multilib** e instala los paquetes de `packages/`.
- Compila `paru` desde AUR (no `paru-bin`, que se rompe al actualizar pacman) y desde AUR instala Helium, Piper, adwaita-qt6,
  phinger-cursors y wlrctl. Si no hay red o falla AUR, el sistema queda
  instalado y te recuerda repetirlo desde el escritorio ya iniciado.
- Configura `locale`, `vconsole`, hostname, zona horaria, usuario en `wheel`,
  sudo, fish y contraseñas.
- Instala el gestor elegido (systemd-boot, GRUB o Limine) con entradas normal y fallback.
  Limine incluye un hook de pacman que recopia su binario a la ESP al actualizar.
- Habilita NetworkManager, Bluetooth, systemd-resolved, timesyncd, earlyoom,
  avahi, UFW, TLP, ananicy-cpp, fstrim, fwupd, paccache y greetd
  (systemd-oomd se desactiva: earlyoom ya cumple esa función).
- Configura zram, DNS privado, sysctl, journald, logind, udev, TLP y earlyoom.
- Copia los dotfiles, los temas, los scripts y el lector Piper.
- Deja el tema **Ink** (`#fdfdfd`, la tinta) y un lienzo cromado liso (`#0b1020`)
  como estado inicial, sin fondos de pantalla incluidos.

---

## Copiar solo los dotfiles (Arch ya instalado)

```bash
cd ink
./install.sh --dotfiles-only
```

- No toca el disco ni necesita root.
- Pregunta si quieres instalar/actualizar paquetes (por defecto **no**).
- Lo reemplazado se **mueve** a `~/.ink-backup-FECHA/` (nada se borra).
- No escribe a través de enlaces simbólicos: si `~/.config/mako` apunta a un
  tema, respalda el enlace y crea una carpeta real en su lugar.
- No toca archivos idénticos y conserva el permiso de ejecución de los scripts.
- Copia también `/usr/local/lib/ink/` con `sudo` (lo usan `ink-doctor` e `ink-hw`).
- No borra otros scripts de `~/.local/bin` que no sean de Ink.
- Recarga waybar, mako y labwc si están abiertos; si no, cierra sesión y vuelve
  a entrar.

Antes de aplicar cambios puedes ver exactamente qué haría:

```bash
./install.sh --dotfiles-only --dry-run
```

Para copiar los dotfiles sin el instalador (o deshacer el último cambio), también
puedes usar el script independiente:

```bash
./dotfiles.sh                 # despliega y respalda lo anterior
./dotfiles.sh --dry-run       # solo muestra lo que haría
./dotfiles.sh --list          # lista las copias ~/.ink-backup-* disponibles
./dotfiles.sh --restore       # devuelve la última copia ~/.ink-backup-*
./dotfiles.sh --restore ~/.ink-backup-20260101-120000
```

`--restore` pide confirmación si se ejecuta en una terminal (`INK_YES=1` la omite),
respalda primero lo que hay ahora, así que tampoco se pierde nada al volver atrás.
El instalador ofrece lo mismo con:

```bash
./install.sh --restore
./install.sh --restore --dry-run
./install.sh --restore ~/.ink-backup-20260101-120000
./install.sh --list
```

`install.sh --dotfiles-only` y `dotfiles.sh` comparten el mismo motor
(`lib/dotfiles.sh`): el resultado es idéntico venga del menú o del script suelto.

Si además quieres los paquetes y la configuración de sistema:

```bash
sudo ./install.sh --packages-only
./install.sh --dotfiles-only
```

`--packages-only` pregunta antes de aplicar la configuración de sistema
(greetd, zram, DNS, sysctl, udev). Si dices que sí, **greetd pasa a ser el
gestor de sesión** y se desactivan gdm/sddm/lightdm/ly si estaban activos.

---

## Scripts opcionales del escritorio

Ya con la sesión iniciada, estos scripts (antes separados en `labwc-ink`)
siguen disponibles en la raíz del proyecto. Son idempotentes y piden `sudo`
solo cuando hace falta.

Para aplicar los ajustes de una vez, usa el lanzador `postinstall.sh` (o su
atajo en el instalador). Llama a los scripts 2, 3, 5 y 6 en orden y continúa
aunque uno falle, para que puedas revisarlo y repetir solo ese paso:

```bash
./ink postinstall           # lo mismo, desde la entrada única
./postinstall.sh            # optimize → privacy → snapshots → wine
./postinstall.sh --yes      # sin preguntas en snapshots y wine (INK_YES=1)
./postinstall.sh 2 3        # solo los pasos indicados (también: privacy snapshots)
./install.sh --postinstall  # lo mismo desde el menú del instalador
```

| Comando | Qué hace |
|---|---|
| `./ink optimize [--country MX]` | zram, earlyoom, espejos (reflector), TLP, fwupd, planificadores de E/S y batería |
| `./ink privacy [dns\|network\|firewall\|hardening]` | DNS privado, MAC estable, UFW y bloqueo de módulos innecesarios |
| `./ink cleanup [--dry-run]` | quita paquetes no usados y encoge la caché de pacman; respeta Wine y los `lib32-*` |
| `./ink snapshots [--bootloader grub\|limine\|none]` | snapper + snap-pac y arranque desde snapshots (GRUB/Limine) |
| `./ink wine` | Wine Staging + winetricks, prefijo con DXVK/vkd3d y `ink-wine` |
| `./ink nvim` | instala dependencias y la configuración de Neovim, y descarga plugins |

Los equivalentes directos son `./scripts/optimize.sh`, `./scripts/privacy.sh`,
`./scripts/cleanup.sh`, `./scripts/snapshots.sh` y `./scripts/wine.sh`. Los
nombres numerados (`./3-privacy.sh dns`) siguen funcionando: son los scripts
originales y no han cambiado de sitio.

Para el doble clic en `.exe`, después de `6-wine.sh` ejecuta una vez
`ink-wine-setup`: asocia los `.exe/.msi/.bat` a `ink-wine`, instala la entrada
`.desktop` y registra `binfmt_misc` (pide `sudo` una sola vez).

### Si falta un gestor de AUR

El instalador (`install.sh --packages-only`) y `5-snapshots.sh` (para Limine)
son los que necesitan AUR. Si no encuentran `paru`/`yay` **en el ISO de Arch**,
te piden terminar la instalación, reiniciar y volver a ejecutar el script ya en
el escritorio normal. Allí:

```bash
sudo ./install.sh --packages-only   # deja paru y los paquetes de AUR
./5-snapshots.sh --bootloader limine
```

`6-wine.sh` solo usa paquetes de los repositorios (si `game-devices-udev` no
está, cae en `steam-devices`), así que funciona sin AUR.

Nunca se compila AUR como root ni se deja a medias sin avisar.

Si un paquete AUR (por ejemplo `helium-browser-bin`) no se descarga en el
instalador pero `paru -S helium-browser-bin` funciona a mano, era un problema
de opciones: el instalador pasaba a paru las opciones de yay para respuestas
automáticas, que paru v2 rechaza antes de descargar nada. Ya se usa solo
`--needed --noconfirm`, se reintenta una vez cada paquete y un fallo no impide
instalar los demás. Para reintentar solo los que faltaron:

```bash
sudo ./install.sh --packages-only   # vuelve a intentar toda la lista de AUR
paru -S helium-browser-bin          # o solo el que falló, como tu usuario
```

---

## Utilidades de Ink en el escritorio

Estos scripts viven en `dotfiles/home/.local/bin/` (se instalan con los
dotfiles) y están en el centro de control `ink-menu` → **Red y audio** y
**Sistema**. También se pueden llamar desde una terminal:

```bash
ink-dns                 # menú: Quad9, Cloudflare, Google, AdGuard o perfil Ink
ink-dns status          # perfil activo y servidores que usa systemd-resolved
ink-dns set cloudflare  # cambio directo, sin menú (auto|quad9|cloudflare|google|adguard)
ink-net                 # IP, puerta, DNS y si va cifrado (aviso + pantalla)
ink-net check           # lo anterior + prueba de salida a Internet
ink-journal             # errores del arranque actual (también: user|boot)
ink-dotfiles apply      # reinstalar dotfiles desde ~/ink (o INK_REPO)
ink-dotfiles dry-run    # ver qué cambiaría, sin tocar nada
ink-dotfiles list       # copias ~/.ink-backup-* disponibles
ink-dotfiles restore    # devolver la última copia (o «restore RUTA»)
```

`ink-dns` escribe `/etc/systemd/resolved.conf.d/20-ink-dns.conf` (pide `sudo`
solo al aplicar) con DoT oportunista y `Domains=~.`, encima del
`10-privacy.conf` de `3-privacy.sh`. Elegir **Perfil Ink (auto)** solo borra
ese archivo: vuelve al DNS que ya tuvieras (NetworkManager o Quad9 de
`3-privacy.sh`) sin perder la configuración de privacidad. En el menú de labwc
(botón derecho) también hay entradas directas de «Cambiar DNS» y «Estado de red».

---

## Capturas

Coloca capturas en `docs/screenshots/` y referéncialas aquí.

## Releases

Los releases se publican al empujar un tag `vX.Y.Z`. Ver [Releases](../../releases) y el [CHANGELOG](CHANGELOG.md).

## Verificación

**Antes de instalar** (o antes de hacer commit), comprueba que el proyecto está
coherente; no toca tu sistema:

```bash
./ink check           # desde la entrada única (recomendado)
./check.sh            # directo
./install.sh --check  # desde el propio instalador
```

Revisa sintaxis de todos los scripts, XML/JSON/Lua, atajos contra `rc.xml`,
paquetes usados, guardias de Wine/optimización/privacidad, `hwscan` contra un
`/sys` simulado, el despliegue real de dotfiles en un HOME temporal y las
pruebas de regresión. Sale con error si algo falla.

Para ejecutar `./check.sh` completo en local necesitas: `bash`, `shellcheck`,
`jq`, `python` (`python3`), `xmllint` (`libxml2`), `fish`, `luajit` y `nvim`
(neovim). Si falta alguno, `check.sh` omite esa validación y al final muestra
un resumen visible de cuántas se omitieron y qué paquete las aporta.

**Después del primer arranque**, confirma que todo lo aplicado está en su sitio:

```bash
bash herramientas/verificar.sh
```

Comprueba mitigaciones, Wi-Fi, servicios, configuración de sistema, librerías
de Ink, dotfiles, paquetes oficiales y AUR, `:checkhealth ink` y `ink-doctor`.
Con `--quiet` solo muestra fallos y avisos.

---

## Primer arranque

1. Entra con tu usuario en `tuigreet` (elige la sesión `labwc` si te la pide).
2. Abre una terminal con `Super+Enter` (`foot`).
3. La primera vez, ejecuta:

   ```bash
   nvim
   ```

   LazyVim descargará sus plugins (necesita Internet). Luego cierra con `:q`.
4. Comprueba el escritorio:

   ```bash
   ink-doctor
   bash herramientas/verificar.sh   # o ./herramientas/verificar.sh
   ```

5. Atajos principales:

   | Atajo | Acción |
   |---|---|
   | `Super+Enter` | terminal foot |
   | `Super+D` | lanzador fuzzel |
   | `Super+B` | Helium |
   | `Super+E` | yazi |
   | `Super+Space` | centro de control `ink-menu` |
   | `Super+W` | cambiar fondo |
   | `Super+C` | color de acento |
   | `Super+F1` | lista de atajos |
   | `Super+F2` | `ink-doctor` |
   | `Impr Pant` | captura completa |

6. Para el lector Piper, descarga la voz por defecto con
   `./ink piper-voice` (guarda `es_AR-daniela-high.onnx` y su `.json` en
   `~/Voces/Piper/`, verifica SHA256 y no vuelve a bajar si ya está bien).
   Luego abre un PDF con `Super+P` o `piper-pdf`.
7. El llavero se crea al abrir Helium por primera vez. Si el navegador pide
   contraseña para guardar credenciales, usa la de tu usuario.

---

## Estética Ink Y2K

El escritorio mantiene la identidad sobria y plateada de **Ink**, con un aire
Y2K sutil: cromo nocturno (`#0b1020`), paneles de acero azulado (`#1a2234`),
biseles plateados, esquinas de 8 px y un guiño de azul holo (`#9fc7ff`).
Sin imagen de fondo por defecto: `swaybg` dibuja el lienzo liso, así que no
hay fondos que ocupen espacio ni se pierdan al reinstalar.

- **Acento:** `#fdfdfd` (la tinta) es el «sello» que marca foco, selección y
  botón de sesión. Cámbialo en caliente con `Super+C` (`ink-theme menu`):
  se propaga a waybar, foot, fuzzel, mako, swaylock, GTK, fish, btop, yazi,
  zathura, fastfetch y los tres temas de labwc.
- **Tema de ventana:** `Ink` (acento configurable con `ink-theme`)
  cromado con matices propios; alterna con `Super+Espacio → Pantalla y color`
  o `ink-theme look`.
- **Fondos opcionales:** el proyecto no incluye imágenes, pero `wallpaper` y
  `Super+W` siguen funcionando. Copia tus fotos a
  `~/.local/share/backgrounds` o `~/Imágenes/Wallpapers` y elígelas con
  `wallpaper pick`. `Super+Shift+C` toma el color dominante del fondo como
  acento (necesita ImageMagick).

---

## Notas y diferencias con el equipo actual

- **Arranque:** systemd-boot por defecto; GRUB y Limine se eligen al instalar.
  Para snapshots en el menú de GRUB/Limine usa `./5-snapshots.sh`.
- **Cifrado:** el instalador ofrece LUKS2 opcional para la raíz (pregunta al inicio). Se desbloquea al arrancar con la passphrase; el initramfs usa `sd-encrypt` (hooks de systemd). La passphrase no se guarda en logs ni en `ink-installer.env`.
- **Secure Boot:** no se configura.
- **Kernel:** el equipo actual usa `linux-cachyos`; aquí se elige entre
  `linux`, `linux-lts` y `linux-zen` (equivalentes de Arch).
- **Repositorios:** se usan los oficiales de Arch + AUR. No se añaden los
  repositorios de CachyOS.
- **Paquetes de CachyOS:** `cachyos-settings`, `cachyos-hooks`,
  `cachyos-drm-awaiter`, `chwd`, `limine-*`, etc. no se instalan.
- **Snapshots:** se configura snapper sin snapshot inicial; `snap-pac` creará
  snapshots en las transacciones de pacman. Revisa `snapper list`.
- **Wi-Fi:** el equipo actual usa `iwd`; el instalador deja `NetworkManager`
  (con `wpa_supplicant`) como gestor principal, más cómodo para escritorio.
  `iwd` ya no se instala; si lo quieres: `sudo pacman -S iwd`.
- **NVIDIA:** se instala `nvidia-open` (Turing o más nuevo); con `linux-lts`,
  `nvidia-open-lts`, y con `linux-zen`, `nvidia-open-dkms`. En portátiles híbridos
  se instalan los drivers de la iGPU y de la NVIDIA. En GPUs más antiguas
  necesitarás el driver propietario correspondiente.
- **AUR:** si falla la compilación de `paru` o de un paquete AUR, el sistema
  sigue instalado. Si estabas en el ISO, reinicia y, ya en el escritorio,
  repite la instalación de paquetes:

  ```bash
  sudo ./install.sh --packages-only
  # o directamente:
  paru -S --needed helium-browser-bin piper-tts-bin adwaita-qt6 phinger-cursors wlrctl
  ```

- **Multilib:** queda activado en `/etc/pacman.conf` para los `lib32-*`.

---

## Solución de problemas

- **No arranca / no aparece el menú:** revisa que el firmware esté en UEFI y
  que la ESP esté montada en `/boot`; ejecuta `bootctl status` y `efibootmgr -v`.
- **La sesión no arranca:** revisa `~/.cache/ink/autostart.log` y prueba
  `labwc` desde una TTY. `ink-doctor` resume qué falta.
- **Sin Internet o el DNS deja de resolver:** ejecuta `ink-net` (o
  `resolvectl status`) y `systemctl status systemd-resolved NetworkManager`.
  `/etc/resolv.conf` debe apuntar a `/run/systemd/resolve/stub-resolv.conf`;
  el instalador y `./install.sh --packages-only` lo enlazan (con copia en
  `/etc/resolv.conf.ink-bak`). Para cambiar de proveedor al instante, `ink-dns`;
  para reparar la configuración Ink a mano: `sudo ./3-privacy.sh dns`.
- **Sin audio:** `systemctl --user status pipewire wireplumber` y
  `wpctl status`; el paquete `sof-firmware` ya se instala.
- **El navegador no guarda contraseñas:** `ink-keyring` o revisa que
  `gnome-keyring-daemon.socket` esté activo.
- **Snapshots:** `sudo snapper -c root list` y
  `sudo snapper -c root create --description "estado inicial"`.
- **Registro de la instalación:** `/root/ink-install.log` dentro del sistema
  nuevo, o `/mnt/root/ink-install.log` desde el ISO si algo falla.

---

## Licencia y créditos

El código propio de este repositorio se publica bajo la licencia **MIT** (ver
`LICENSE`). La configuración de Neovim incluye LazyVim, distribuido bajo
Apache 2.0; conserva su aviso en
`dotfiles/home/.config/nvim/LICENSE`.

Los dotfiles, temas y scripts son los de tu equipo Ink. Los paquetes
pertenecen a Arch Linux, AUR y sus respectivos autores. Este instalador solo
los organiza y los vuelve a desplegar.
