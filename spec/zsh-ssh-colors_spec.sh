# shellcheck shell=bash disable=all
Describe 'zsh-ssh-colors.plugin.zsh'
  Include ./zsh-ssh-colors.plugin.zsh

  Describe 'ssh_colors_destination'
    It 'finds a bare host'
      When call ssh_colors_destination nas
      The output should equal 'nas'
    End

    It 'strips a user@ prefix'
      When call ssh_colors_destination alice@nas
      The output should equal 'nas'
    End

    It 'ignores a trailing command'
      When call ssh_colors_destination nas uptime
      The output should equal 'nas'
    End

    It 'skips bare flags'
      When call ssh_colors_destination -v -A nas
      The output should equal 'nas'
    End

    # `ssh -l alice nas` would otherwise report 'alice' as the destination.
    It 'skips the value of an option that takes one'
      When call ssh_colors_destination -l alice nas
      The output should equal 'nas'
    End

    It 'skips a port argument'
      When call ssh_colors_destination -p 2222 nas
      The output should equal 'nas'
    End

    Describe 'separate interface, tag and control-socket values'
      Parameters
        -B example0
        -P production
        -S '/tmp/control socket'
      End
      It "skips the value of $1 before finding the host"
        When call ssh_colors_destination "$1" "$2" alice@nas uptime
        The output should equal 'nas'
      End
    End

    Describe 'ssh:// destinations'
      Parameters
        ssh://nas nas
        ssh://nas/ nas
        ssh://alice@nas:2222 nas
        'ssh://alice@[fd00::1]:2222' fd00::1
      End
      It "finds the host in $1"
        When call ssh_colors_destination -v "$1" uptime
        The output should equal "$2"
      End
    End

    # Only a URI carries a port. A plain IPv6 address must survive whole.
    It 'leaves colons in a plain destination alone'
      When call ssh_colors_destination alice@fd00::1
      The output should equal 'fd00::1'
    End

    It 'handles the glued -ovalue form'
      When call ssh_colors_destination -oStrictHostKeyChecking=no nas
      The output should equal 'nas'
    End

    It 'handles several options before the host'
      When call ssh_colors_destination -i ~/.ssh/id -p 22 -A nas ls -la
      The output should equal 'nas'
    End

    It 'fails when there is no destination'
      When call ssh_colors_destination -v
      The status should be failure
    End
  End

  Describe 'ssh_colors_lookup'
    setup() {
      zstyle ':ssh-colors:host' nas '#2d1b4d'
      zstyle ':ssh-colors:host' pi '#1a3a2a'
    }
    cleanup() {
      zstyle -d ':ssh-colors:host'
      zstyle -d ':ssh-colors:pattern'
      ZSH_SSH_COLORS_PATTERNS=()
    }
    BeforeEach 'setup'
    AfterEach 'cleanup'

    It 'returns the colour for a mapped host'
      When call ssh_colors_lookup nas
      The output should equal '#2d1b4d'
    End

    It 'fails for an unmapped host'
      When call ssh_colors_lookup unknown
      The status should be failure
      The output should equal ''
    End

    # Substring matching would tint 'api-staging' the same as 'api', which is
    # exactly the confusion this plugin exists to prevent.
    It 'does not match a host that merely contains a mapped name'
      When call ssh_colors_lookup nas-staging
      The status should be failure
    End

    It 'fails on an empty destination'
      When call ssh_colors_lookup ''
      The status should be failure
    End

    Describe 'patterns'
      It 'matches a registered pattern'
        run_it() {
          ZSH_SSH_COLORS_PATTERNS=('prod-*')
          zstyle ':ssh-colors:pattern' 'prod-*' '#4d1b1b'
          ssh_colors_lookup prod-web-01
        }
        When call run_it
        The output should equal '#4d1b1b'
      End

      It 'prefers an exact host mapping over a pattern'
        run_it() {
          ZSH_SSH_COLORS_PATTERNS=('n*')
          zstyle ':ssh-colors:pattern' 'n*' '#000000'
          ssh_colors_lookup nas
        }
        When call run_it
        The output should equal '#2d1b4d'
      End

      It 'ignores a pattern that does not match'
        run_it() {
          ZSH_SSH_COLORS_PATTERNS=('prod-*')
          zstyle ':ssh-colors:pattern' 'prod-*' '#4d1b1b'
          ssh_colors_lookup dev-web-01
        }
        When call run_it
        The status should be failure
      End
    End
  End

  Describe 'the ssh wrapper'
    setup() {
      zstyle ':ssh-colors:host' nas '#2d1b4d'
      # Stand in for the real binary. `command ssh` bypasses functions, so the
      # fake has to be on PATH.
      FAKEBIN="$(mktemp -d)"
      cat > "$FAKEBIN/ssh" <<'EOF'
#!/bin/sh
echo "ssh called: $*"
exit "${FAKE_SSH_EXIT:-0}"
EOF
      chmod +x "$FAKEBIN/ssh"
      PATH="$FAKEBIN:$PATH"
      hash -r
    }
    cleanup() { rm -rf "$FAKEBIN"; zstyle -d ':ssh-colors:host'; }
    BeforeEach 'setup'
    AfterEach 'cleanup'

    # ShellSpec captures stdout in a file, so terminal behaviour needs a real
    # pseudo-terminal. Prints what the terminal received, minus the carriage
    # returns it adds, and returns the status of the command.
    on_terminal() {
      zmodload zsh/zpty || return 99
      local received='' chunk
      zpty spec_tty "${(j: :)${(q)@}}; print -r -- \$? > ${(q)FAKEBIN}/status"
      while zpty -r spec_tty chunk; do received+=$chunk; done
      zpty -d spec_tty
      print -rn -- "${received//$'\r'/}"
      return "$(<"$FAKEBIN/status")"
    }

    It 'passes every argument through untouched'
      When call ssh -p 22 nas uptime
      The output should include 'ssh called: -p 22 nas uptime'
    End

    It 'sets and resets the background for a mapped host'
      When call on_terminal ssh nas
      The output should equal $'\033]11;#2d1b4d\007ssh called: nas\n\033]111\007'
    End

    It 'colours an ssh:// destination'
      When call on_terminal ssh ssh://alice@nas:2222
      The output should equal $'\033]11;#2d1b4d\007ssh called: ssh://alice@nas:2222\n\033]111\007'
    End

    It 'emits no escapes for an unmapped host'
      When call on_terminal ssh someotherhost
      The output should equal 'ssh called: someotherhost'
    End

    # Run from a terminal, as a person would. Colour codes in the file or pipe
    # corrupt the data, and codes on the terminal would mean a stray write.
    It 'keeps escapes out of output redirected to a file'
      to_file() { FAKE_SSH_EXIT=7 ssh nas > "$FAKEBIN/captured"; }
      When call on_terminal to_file
      The status should equal 7
      The output should equal ''
      The contents of file "$FAKEBIN/captured" should equal 'ssh called: nas'
    End

    It 'keeps escapes out of piped output'
      to_pipe() {
        FAKE_SSH_EXIT=7 ssh nas | cat > "$FAKEBIN/captured"
        return "${pipestatus[1]}"
      }
      When call on_terminal to_pipe
      The status should equal 7
      The output should equal ''
      The contents of file "$FAKEBIN/captured" should equal 'ssh called: nas'
    End

    # Ctrl-C kills ssh and also aborts the wrapper function, so code that
    # merely follows the ssh call never runs. Needs an interactive shell,
    # because that is where zsh handles the interrupt instead of dying.
    It 'resets the background when Ctrl-C interrupts ssh'
      interrupt_ssh() {
        cat > "$FAKEBIN/ssh" <<'EOF'
#!/bin/sh
echo connected
exec sleep 10
EOF
        zmodload zsh/zpty || return 99
        local received chunk
        zpty spec_tty "/bin/zsh -f -i -c 'source ./zsh-ssh-colors.plugin.zsh
          zstyle :ssh-colors:host nas \"#2d1b4d\"
          zshexit() { setopt > \"$FAKEBIN/options-after\"; }
          setopt > \"$FAKEBIN/options-before\"
          ssh nas; print next-command-ran'; print -r -- \$? > ${(q)FAKEBIN}/status"
        zpty -r -m spec_tty received '*connected*'
        zpty -w -n spec_tty $'\003'
        while zpty -r spec_tty chunk; do received+=$chunk; done
        zpty -d spec_tty
        print -rn -- "$received"
        return "$(<"$FAKEBIN/status")"
      }
      When call interrupt_ssh
      The status should equal 130
      The output should start with $'\033]11;#2d1b4d\007connected'
      The output should end with $'\033]111\007'
      The output should not include 'next-command-ran'
      The contents of file "$FAKEBIN/options-after" should equal "$(<"$FAKEBIN/options-before")"
    End

    # Both options abandon a function at the first failure, which could skip
    # ssh itself or the reset. A fresh shell is needed because errexit does not
    # act in shells forked from ShellSpec.
    Describe 'shells that stop on errors'
      Parameters
        errexit
        errreturn
      End
      fail_with_option() {
        FAKE_SSH_EXIT=7 /bin/zsh -f -c '
          source ./zsh-ssh-colors.plugin.zsh
          zstyle :ssh-colors:host nas "#2d1b4d"
          setopt $1
          ssh $2' zsh "$1" "$2"
      }

      It "still runs ssh for an unmapped host under $1"
        When call on_terminal fail_with_option "$1" someotherhost
        The status should equal 7
        The output should equal 'ssh called: someotherhost'
      End

      It "still resets the background after a failure under $1"
        When call on_terminal fail_with_option "$1" nas
        The status should equal 7
        The output should equal $'\033]11;#2d1b4d\007ssh called: nas\n\033]111\007'
      End

      It "leaves the caller's options alone under $1"
        compare_options() (
          setopt "$1"
          setopt > "$FAKEBIN/options-before"
          ssh nas
          setopt > "$FAKEBIN/options-after"
        )
        When call on_terminal compare_options "$1"
        The output should include 'ssh called: nas'
        The contents of file "$FAKEBIN/options-before" should include "$1"
        The contents of file "$FAKEBIN/options-after" should equal "$(<"$FAKEBIN/options-before")"
      End
    End

    # Patterns are matched with the caller's options, so the wrapper must not
    # reset them all.
    It 'honours extendedglob in a host pattern'
      run_it() {
        setopt extendedglob
        ZSH_SSH_COLORS_PATTERNS=('prod-<->~prod-0')
        zstyle ':ssh-colors:pattern' 'prod-<->~prod-0' '#4d1b1b'
        ssh prod-1
      }
      When call on_terminal run_it
      The output should start with $'\033]11;#4d1b1b\007'
    End

    It 'preserves the exit status of the real ssh'
      run_it() { FAKE_SSH_EXIT=255 ssh nas; }
      When call run_it
      The status should equal 255
      The output should include 'ssh called'
    End

    # The reset has to happen even when the session failed, or the terminal
    # stays tinted for the rest of its life.
    It 'still resets the background after a failed session'
      run_it() { FAKE_SSH_EXIT=255 ssh nas; }
      When call on_terminal run_it
      The status should equal 255
      The output should end with $'\033]111\007'
    End

    Describe 'interface and tag options'
      Parameters
        -B example0
        -P production
      End

      # Print each argument separately so spaces cannot hide changed boundaries.
      run_with_args() {
        cat > "$FAKEBIN/ssh" <<'EOF'
#!/bin/sh
printf '<%s>' "$@"
exit "${FAKE_SSH_EXIT:-0}"
EOF
        on_terminal ssh "$@" alice@nas 'two words'
      }

      It "colours the host after $1 and preserves every argument"
        expected="$(printf '\033]11;#2d1b4d\007<%s><%s><alice@nas><two words>\033]111\007' "$1" "$2")"
        When call run_with_args "$1" "$2"
        The status should be success
        The output should equal "$expected"
      End

      It "resets after a failed fake SSH session with $1"
        run_failed() { FAKE_SSH_EXIT=255 run_with_args "$@"; }
        expected="$(printf '\033]11;#2d1b4d\007<%s><%s><alice@nas><two words>\033]111\007' "$1" "$2")"
        When call run_failed "$1" "$2"
        The status should equal 255
        The output should equal "$expected"
      End
    End
  End
  Describe 'SSH forwarding destinations'
    Parameters
      -J jump@bastion
      -L '8080:localhost:80'
      -R '9090:localhost:90'
      -W 'internal:22'
      -F '/tmp/config with spaces'
    End
    It "does not mistake the $1 value for the host being coloured"
      When call ssh_colors_destination "$1" "$2" alice@production uptime
      The output should equal 'production'
    End
  End

End
