# tuios aliases
alias t=tuios
alias tn='tuios new'
alias tsn='tuios run-command ShowNotification'

# Worktree navigation: wt = worktree, c = cd, s = session.
alias wtc='worktree-cd'
alias wts='worktree-session'

# systemd
if type -q systemctl
  alias s="sudo systemctl"
  alias us="systemctl --user"
end
alias g=git
alias v=nvim
alias vi='nvim -u NORC'

# npm registry
alias npmjs='npm --registry https://registry.npmjs.org/'
alias cnpm='npm --registry https://registry.npmmirror.com/'


# dotfiles
alias cfg='git --git-dir=$HOME/.dotfiles/ --work-tree=$HOME'
alias dv='env GIT_DIR=$HOME/.dotfiles nvim'

if type -q zoxide
  zoxide init fish | source
  set -gx _ZO_ECHO 1
  alias zz="z \$PWD"
end

if type -q bun
  fish_add_path $HOME/.bun/bin/
end

if type -q go
  fish_add_path $HOME/go/bin/
end
