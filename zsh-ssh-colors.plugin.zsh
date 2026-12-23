# zsh-ssh-colors — tint the terminal background by SSH destination.
#
# Running the same command on the wrong host is a whole category of mistake
# that a glance can prevent. This wraps ssh so the terminal background changes
# colour for hosts you have mapped, and resets when the session ends.
#
# Configure with zstyle, keyed on the destination as you type it:
#
#     zstyle ':ssh-colors:host' nas '#2d1b4d'
#     zstyle ':ssh-colors:host' prod '#4d1b1b'
#
# Matching is exact against the host argument with any user@ prefix stripped.
# Exact, not glob: a substring match on 'api' would also tint 'api-staging',
# which is precisely the confusion this is meant to prevent. To match a family
# of hosts, map each one, or set a pattern explicitly:
#
#     zstyle ':ssh-colors:pattern' 'prod-*' '#4d1b1b'
#
# Uses OSC 11 to set the background and OSC 111 to reset it. Both are widely
# supported (xterm, WezTerm, iTerm2, kitty, Alacritty, foot). Terminals that
# do not understand them ignore them.

# Patterns to try after an exact lookup misses. zstyle has no "enumerate keys"
# API, so the pattern list has to live somewhere it can be iterated.
typeset -ga ZSH_SSH_COLORS_PATTERNS

# Look up the colour for a destination. Exact zstyle first, then patterns.
# Public, so a prompt or another wrapper can ask the same question.
ssh_colors_lookup() {
  local dest=$1 color='' pattern
  [[ -n "$dest" ]] || return 1

  if zstyle -s ':ssh-colors:host' "$dest" color && [[ -n "$color" ]]; then
    print -r -- "$color"
    return 0
  fi

  # zstyle has no "list every key" API, so patterns are kept in an array the
  # user appends to.
  for pattern in "${ZSH_SSH_COLORS_PATTERNS[@]}"; do
    if [[ "$dest" == ${~pattern} ]]; then
      if zstyle -s ':ssh-colors:pattern' "$pattern" color && [[ -n "$color" ]]; then
        print -r -- "$color"
        return 0
      fi
    fi
  done
  return 1
}

# Pull the destination out of an ssh command line: the first non-option
# argument, with any user@ prefix and ssh:// URI parts removed.
#
# The skip list matters. `ssh -l alice nas` would otherwise report 'alice' as
# the destination, and `ssh nas uptime` has to still resolve to 'nas' rather
# than 'uptime'.
ssh_colors_destination() {
  local arg skip=0
  for arg in "$@"; do
    if (( skip )); then skip=0; continue; fi
    case "$arg" in
      # Options that take a separate value.
      -[BbcDEeFIiJLlmOoPpQRSWw]) skip=1 ;;
      # A bare flag, or the glued -ovalue form.
      -*) ;;
      # ssh://[user@]host[:port], where an IPv6 host is in square brackets.
      ssh://*)
        arg=${${arg#ssh://}%%/*}
        arg=${arg##*@}
        if [[ "$arg" == \[*\]* ]]; then
          arg=${${arg#\[}%%\]*}
        else
          arg=${arg%%:*}
        fi
        print -r -- "$arg"; return 0 ;;
      *) print -r -- "${arg##*@}"; return 0 ;;
    esac
  done
  return 1
}

ssh() {
  # Under errexit or errreturn a failed lookup would skip ssh, and a failed ssh
  # could skip the reset. Not `emulate -L zsh`, which would also turn off
  # options such as extendedglob that host patterns may rely on.
  setopt localoptions noerrexit noerrreturn
  local dest color=''
  # Only colour when stdout is a terminal. In a file or a pipe the codes would
  # corrupt the remote command's output.
  [[ -t 1 ]] && dest=$(ssh_colors_destination "$@") &&
    color=$(ssh_colors_lookup "$dest")

  if [[ -z "$color" ]]; then
    command ssh "$@"
    return
  fi

  # Ctrl-C aborts this function as well as ssh. An always block still runs, and
  # the construct keeps the exit status of ssh.
  {
    printf '\033]11;%s\007' "$color"
    command ssh "$@"
  } always {
    printf '\033]111\007'
  }
}
