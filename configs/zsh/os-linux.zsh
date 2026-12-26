# zsh/os-linux.zsh — Linux plugin locations + env consumed by common.zsh.
#
# Two sources, both reproducible (see packages/zsh-plugins.txt for the why):
#   • Arch packages (packages/arch.txt): zsh-autosuggestions, zsh-completions
#   • pinned git checkouts under $ZSH_PLUGINS, made by setup.sh: fzf-tab,
#     fast-syntax-highlighting
# Over SSH the terminal names itself, and a server may not know it (xterm-ghostty, xterm-rex).
# Without a definition nothing can move the cursor, so take the one everybody has.
(( ${#terminfo} )) || export TERM=xterm-256color

# macOS sets these in /etc/zshrc; here nobody does, and the default is to keep nothing.
: ${HISTFILE:=$HOME/.zsh_history}
(( SAVEHIST )) || { HISTSIZE=2000; SAVEHIST=1000; }

ZSH_PLUGINS="$HOME/.local/share/zsh/plugins"
ZSH_PLUGIN_FZF_TAB="$ZSH_PLUGINS/fzf-tab/fzf-tab.plugin.zsh"
ZSH_PLUGIN_FSH="$ZSH_PLUGINS/fast-syntax-highlighting/fast-syntax-highlighting.plugin.zsh"
# The package installs its functions here. zsh already has this directory on $fpath;
# naming it keeps common.zsh the same on both OSes.
ZSH_COMPLETIONS_FPATH="/usr/share/zsh/site-functions"
export FAST_WORK_DIR="$HOME/.config/fsh"

# The path differs by distro: Arch nests it under /usr/share/zsh/plugins, others drop
# it in /usr/share. First one that exists wins.
ZSH_PLUGIN_AUTOSUGGEST=""
for _p in \
  /usr/share/zsh/plugins/zsh-autosuggestions/zsh-autosuggestions.zsh \
  /usr/share/zsh-autosuggestions/zsh-autosuggestions.zsh \
  "$ZSH_PLUGINS/zsh-autosuggestions/zsh-autosuggestions.zsh"
do
  [[ -r "$_p" ]] && { ZSH_PLUGIN_AUTOSUGGEST="$_p"; break; }
done
unset _p
