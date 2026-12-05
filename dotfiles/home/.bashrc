#
# ~/.bashrc
#

# If not running interactively, don't do anything
[[ $- != *i* ]] && return

# Fish es el shell principal; esto mantiene bash coherente si se abre a mano.
: "${EDITOR:=nvim}"; export EDITOR
: "${VISUAL:=nvim}"; export VISUAL

alias ls='ls --color=auto'
alias grep='grep --color=auto'
PS1='[\u@\h \W]\$ '
