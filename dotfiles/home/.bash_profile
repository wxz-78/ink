#
# ~/.bash_profile
#

# Cargar configuración interactiva también en shells de login.
if [ -f ~/.bashrc ]; then
    . ~/.bashrc
fi

# Asegurar PATH local en sesiones de login (por si no se pasó por .bashrc).
case ":$PATH:" in
    *:"$HOME/.local/bin":*) ;;
    *) export PATH="$HOME/.local/bin:$PATH" ;;
esac
