# Arch Linux + Ink

Instalador guiado (estilo `archinstall`) que reconstruye tu equipo actual:
Arch Linux en UEFI, btrfs con subvolúmenes y snapshots, zram, gestor de arranque a elegir (systemd-boot, GRUB o Limine),
`greetd` + `tuigreet` y la sesión **labwc** con el tema **Ink**, sus scripts,
Waybar, foot, fuzzel, mako, fish, Neovim/LazyVim y el lector de PDF con Piper.

Todo está en español y está pensado para no improvisar: primero pregunta,
muestra un resumen y exige escribir palabras de confirmación antes de borrar
un disco.

---

## Contenido

Proyecto unificado: instalador de Arch, escritorio **labwc Ink** y configuración
**Neovim/LazyVim Ink** en un solo árbol.

```
ink/
├── install.sh                  Lanzador principal (menú: completo, dotfiles, paquetes, restaurar)
├── dotfiles.sh                 Copia de dotfiles con --dry-run y --restore
├── nvim.sh                     Instalador autónomo de Neovim (deps + config)
├── check.sh                    Verificación del proyecto (sintaxis, configs, pruebas)
├── 2-optimize.sh               Memoria, disco, espejos, batería y arranque
├── 3-privacy.sh                DNS privado, firewall y endurecimiento
├── 4-cleanup.sh                Limpieza de paquetes y caché de pacman
├── 5-snapshots.sh              snapper + snap-pac y arranque desde snapshots
├── 6-wine.sh                   Wine Staging + winetricks y prefijo listo
├── lib/
│   ├── comun.sh                Colores, preguntas, discos, GPU, utilidades
│   ├── paquetes.sh             Listas, multilib, paru y AUR (con aviso si es el ISO)
│   ├── sistema.sh              Particiones, montaje, chroot, arranque, servicios
│   ├── dotfiles.sh             Copia segura de dotfiles y estado de Ink
│   ├── chroot.sh               Configuración dentro del sistema nuevo
│   ├── common.sh               Utilidades de sesión (aur_helper, keep_pkgs…)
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
│   ├── .local/share/themes/    Ink, Rosa y Violeta
│   ├── .local/share/backgrounds/  4 fondos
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

3. Responde el cuestionario:

   - disco destino (se muestra con `lsblk`);
   - escribir **BORRAR** y luego **INSTALAR** (dos confirmaciones);
   - btrfs (recomendado) o ext4;
   - kernel `linux`, `linux-lts` o `linux-zen`;
   - GPU Intel / AMD / NVIDIA / híbrida (Intel+NVIDIA, AMD+NVIDIA) / ninguna;
   - desactivar SMT (`mitigations=auto,nosmt`) o dejarlo activo;
   - usuario, hostname, contraseñas, zona horaria, locale y teclado;
   - revisión final antes de tocar el disco.

4. Al terminar: quita el USB, reinicia y entra con tu usuario.

> **Protecciones antes de borrar:** el instalador no acepta el disco desde el
> que arrancó el ISO ni el disco que contiene el sistema en ejecución. Si el
> disco elegido tiene particiones montadas, se detiene sin escribir nada; y si
> tiene menos de 20 GiB pide una confirmación extra. Primero se escribe
> `BORRAR` y después `INSTALAR`; nunca hay un borrado silencioso.

### Qué hace exactamente

- Borra el disco y crea GPT: ESP FAT32 de 1 GiB + raíz btrfs/ext4.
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
- Copia los dotfiles, los temas, los fondos, los scripts y el lector Piper.
- Deja el tema **Violeta** (`#a596c8`) y el fondo `3.png` como estado inicial.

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
./dotfiles.sh --restore       # devuelve la última copia ~/.ink-backup-*
./dotfiles.sh --restore ~/.ink-backup-20260101-120000
```

`--restore` respalda primero lo que hay ahora, así que tampoco se pierde nada al
volver atrás. El instalador ofrece lo mismo con:

```bash
./install.sh --restore
./install.sh --restore --dry-run
./install.sh --restore ~/.ink-backup-20260101-120000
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
solo cuando hace falta:

| Script | Qué hace |
|---|---|
| `./2-optimize.sh [--country MX]` | zram, earlyoom, espejos (reflector), TLP, fwupd, planificadores de E/S y batería |
| `./3-privacy.sh [dns network firewall hardening]` | DNS privado, MAC estable, UFW y bloqueo de módulos innecesarios |
| `./4-cleanup.sh [--dry-run]` | quita paquetes no usados y encoge la caché de pacman; respeta Wine y los `lib32-*` |
| `./5-snapshots.sh [--bootloader grub\|limine\|none]` | snapper + snap-pac y arranque desde snapshots (GRUB/Limine) |
| `./6-wine.sh` | Wine Staging + winetricks, prefijo con DXVK/vkd3d y `ink-wine` |
| `./nvim.sh` | instala dependencias y la configuración de Neovim, y descarga plugins |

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

---

## Verificación

**Antes de instalar** (o antes de hacer commit), comprueba que el proyecto está
coherente; no toca tu sistema:

```bash
./check.sh          # directo
./install.sh --check  # desde el propio instalador
```

Revisa sintaxis de todos los scripts, XML/JSON/Lua, atajos contra `rc.xml`,
paquetes usados, guardias de Wine/optimización/privacidad, `hwscan` contra un
`/sys` simulado, el despliegue real de dotfiles en un HOME temporal y las
pruebas de regresión. Sale con error si algo falla.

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

6. Para el lector Piper, coloca una voz `.onnx` en `~/Voces/Piper/`
   (por ejemplo `es_AR-daniela-high.onnx`, la voz por defecto del lector) y
   abre un PDF con `Super+P` o `piper-pdf`.
7. El llavero se crea al abrir Helium por primera vez. Si el navegador pide
   contraseña para guardar credenciales, usa la de tu usuario.

---

## Notas y diferencias con el equipo actual

- **Arranque:** systemd-boot por defecto; GRUB y Limine se eligen al instalar.
  Para snapshots en el menú de GRUB/Limine usa `./5-snapshots.sh`.
- **Cifrado:** no se implementa LUKS. El equipo actual tampoco usa cifrado de
  disco; si lo quieres, hazlo antes de ejecutar el instalador o añade LUKS a
  mano.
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

Los dotfiles, temas, fondos y scripts son los de tu equipo Ink. Los paquetes
pertenecen a Arch Linux, AUR y sus respectivos autores. Este instalador solo
los organiza y los vuelve a desplegar.
