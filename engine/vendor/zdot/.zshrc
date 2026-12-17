# browser terminal shim: load the user's own .zshrc, then keep the prompt plain.
# Powerline-style prompts need a patched font that this pane does not ship, so they would show as empty boxes.
# /etc/zshrc pointed HISTFILE at this folder, which is inside the app in an installed copy. Hand ZDOTDIR back before
# the user's .zshrc too, so compinit does not write .zcompdump here.
[[ "$HISTFILE" == "$ZDOTDIR/.zsh_history" ]] && HISTFILE="${FLISK_ZDOTDIR_ORIG:-$HOME}/.zsh_history"
ZDOTDIR="${FLISK_ZDOTDIR_ORIG:-$HOME}"; unset FLISK_ZDOTDIR_ORIG
[[ -r "$ZDOTDIR/.zshrc" ]] && source "$ZDOTDIR/.zshrc"
if [[ -z "$FLISK_TERM_FANCY_PROMPT" ]]; then
  _flisk_plain_prompt() { PROMPT='%F{blue}%~%f %F{green}%#%f '; RPROMPT=''; RPS1=''; }
  precmd_functions+=(_flisk_plain_prompt)
fi
