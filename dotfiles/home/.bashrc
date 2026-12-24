#
# ~/.bashrc
#

# If not running interactively, don't do anything
[[ $- != *i* ]] && return

# Fish es el shell principal; esto mantiene bash coherente si se abre a mano.
# Este archivo actúa como fallback: mismo entorno y atajos básicos que en fish.

# --- Entorno ---------------------------------------------------------------
: "${EDITOR:=nvim}"; export EDITOR
: "${VISUAL:=nvim}"; export VISUAL
: "${BROWSER:=helium-browser}"; export BROWSER

# PATH: binarios locales del usuario (pip, cargo, scripts de Ink, etc.)
case ":$PATH:" in
    *:"$HOME/.local/bin":*) ;;
    *) export PATH="$HOME/.local/bin:$PATH" ;;
esac

# --- Historial -------------------------------------------------------------
HISTSIZE=10000
HISTFILESIZE=20000
HISTCONTROL=ignoreboth:erasedups   # sin duplicados ni comandos con espacio inicial
shopt -s histappend                  # anexar, no sobrescribir
shopt -s checkwinsize                # recalcular filas/columnas tras cada comando
shopt -s cmdhist                     # multilínea en una sola entrada
PROMPT_COMMAND="history -a${PROMPT_COMMAND:+; $PROMPT_COMMAND}"   # guardar al instante (varias terminales) sin pisar lo que ya hubiera

# --- Prompt ----------------------------------------------------------------
# Dos líneas: ruta (y rama git si existe) / símbolo según éxito o fallo.
__ink_git_branch() {
    # Una sola llamada a git (como en fish): rama + estado sucio (incluye archivos sin seguimiento).
    local out line b="" oid="" dirty=""
    out=$(git status --porcelain=v2 --branch 2>/dev/null) || return 0
    while IFS= read -r line; do
        case $line in
            '# branch.head '*) b=${line#'# branch.head '} ;;
            '# branch.oid '*)  oid=${line#'# branch.oid '} ;;
            '#'*) ;;
            *) dirty=" ✱"; break ;;
        esac
    done <<< "$out"
    [ "$b" = '(detached)' ] && b=${oid:0:7}
    printf ' \[\e[38;5;245m\]%s%s\[\e[0m\]' "$b" "$dirty"
}

__ink_prompt() {
    local last=$?
    local sym color
    if [ "$last" -eq 0 ]; then
        sym='●'; color='38;5;141'   # acento (lavanda por defecto)
    else
        sym="○ $last"; color='97'
    fi
    PS1="\[\e[1;97m\]\w\[\e[0m\]$(__ink_git_branch)\n\[\e[${color}m\]${sym}\[\e[0m\] "
}
PROMPT_COMMAND="__ink_prompt${PROMPT_COMMAND:+; $PROMPT_COMMAND}"

# --- Alias y atajos --------------------------------------------------------
if command -v eza >/dev/null 2>&1; then
    alias ls='eza --group-directories-first --icons=auto'
    alias ll='eza -lh --group-directories-first --icons=auto'
    alias la='eza -lah --group-directories-first --icons=auto'
else
    alias ls='ls --color=auto --group-directories-first'
    alias ll='ls -lh --color=auto --group-directories-first'
    alias la='ls -lah --color=auto --group-directories-first'
fi

command -v bat >/dev/null 2>&1 && alias cat='bat --paging=never --theme=ansi'
alias grep='grep --color=auto'
alias diff='diff --color=auto'
alias ip='ip -color=auto'

# Git rápido (equivalente a los abbr de fish)
alias g='git'
alias gs='git status -sb'
alias gl='git log --oneline --graph -15'
alias gd='git diff'

# Actualizar sistema (repos + AUR), igual que en fish
if command -v paru >/dev/null 2>&1; then
    alias update='paru -Syu'
elif command -v yay >/dev/null 2>&1; then
    alias update='yay -Syu'
else
    alias update='sudo pacman -Syu'
fi

# yazi: al salir, cd al directorio donde te quedaste
y() {
    local tmp cwd
    tmp="$(mktemp -t "yazi-cwd.XXXXXX")"
    command yazi "$@" --cwd-file="$tmp"
    if cwd="$(command cat -- "$tmp")" && [ -n "$cwd" ] && [ "$cwd" != "$PWD" ]; then
        builtin cd -- "$cwd" || return
    fi
    rm -f -- "$tmp"
}

# man con colores (usa bat si está disponible)
if command -v bat >/dev/null 2>&1; then
    export MANPAGER="sh -c 'col -bx | bat -l man -p --theme=ansi'"
fi

# Comando no encontrado: sugiere paquete (pacman -F)
command_not_found_handle() {
    printf 'bash: %s: no existe la orden\n' "$1" >&2
    if command -v pacman >/dev/null 2>&1; then
        local pkg
        pkg=$(pacman -F -q -- "usr/bin/$1" 2>/dev/null | head -n1)
        [ -n "$pkg" ] && printf '     lo trae: %s  →  sudo pacman -S %s\n' "$pkg" "$pkg" >&2
    fi
    return 127
}

# --- Integraciones opcionales ----------------------------------------------
# Autocompletado del sistema (si existe)
if ! shopt -oq posix; then
    if [ -r /usr/share/bash-completion/bash_completion ]; then
        . /usr/share/bash-completion/bash_completion
    elif [ -r /etc/bash_completion ]; then
        . /etc/bash_completion
    fi
fi

command -v zoxide >/dev/null 2>&1 && eval "$(zoxide init bash)"
command -v fzf >/dev/null 2>&1 && eval "$(fzf --bash 2>/dev/null)"
