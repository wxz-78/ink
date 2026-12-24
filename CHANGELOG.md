# Changelog

Formato basado en [Keep a Changelog](https://keepachangelog.com/es/1.1.0/).

## [Unreleased]

### Añadido
- Instalador: opción opcional de cifrado de disco con LUKS2 (passphrase pedida dos veces, `sd-encrypt`, soporte en systemd-boot/GRUB/Limine).
- `./ink piper-voice`: descarga la voz `es_AR-daniela-high` de Piper a `~/Voces/Piper/` con verificación SHA256, reintento y sin sobrescribir si ya es válida.
- `piper-pdf`: aviso claro cuando falta la voz, sugiriendo `./ink piper-voice`.
- CI: workflow de instalación en VM (QEMU/OVMF) nocturno y manual (`vm-install.yml`).
- CI: workflow de releases al empujar un tag `vX.Y.Z`.
- README: sección «Estética Ink Y2K», sección de capturas y enlace a Releases; documentación de dependencias de verificación local.

### Eliminado
- Los 4 fondos de pantalla incluidos en `dotfiles/home/.local/share/backgrounds/`. La carpeta sigue creándose y `wallpaper` / `Super+W` siguen disponibles para imágenes propias.

### Corregido
- `ink-dns`: la prueba de pkexec ya funciona cuando se ejecuta como root (CI) mediante `INK_UID`.
- `lib/dotfiles.sh`: el estado inicial ya no siembra `backgrounds/3.png` (una imagen que no existe al no incluir fondos); el arranque usa el lienzo cromado liso de `swaybg`.

### Cambiado
- Librería shell unificada en `lib/comun.sh` (se elimina `lib/common.sh`).
- Estética **Y2K sutil** en todo el escritorio: cromo nocturno (`#0b1020`), biseles plateados, esquinas de 8 px y acentos holo apagados (`#9fc7ff`) en labwc (Ink, Violeta y Rosa), waybar, GTK, fuzzel, foot, mako, swaylock, btop, fastfetch, imv, mpv, yazi, zathura, fish y la paleta de Neovim. El acento de fábrica sigue siendo `#fdfdfd` y `ink-theme` funciona igual.
- `check.sh`: nueva guardia de coherencia entre el fondo de `foot.ini` y la paleta de Neovim, y comprobación de que no se reintroduce el fondo de fábrica.
