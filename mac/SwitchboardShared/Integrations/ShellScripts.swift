// The shell side of contract I1. The rc blocks never change between versions; the functions live in files
// Switchboard rewrites on install, so an update needs no rc edit.
enum ShellScripts {
    static let posixBlock = #"""
    # Switchboard: `claude` runs as the account chosen in the menu bar. Turn it off in Switchboard Settings.
    if [ -r "$HOME/.switchboard/shell/claude.sh" ]; then . "$HOME/.switchboard/shell/claude.sh"; fi
    """#

    static let fishBlock = #"""
    # Switchboard: `claude` runs as the account chosen in the menu bar. Turn it off in Switchboard Settings.
    if test -r "$HOME/.switchboard/shell/claude.fish"; source "$HOME/.switchboard/shell/claude.fish"; end
    """#

    // zsh and bash 3.2. `function claude` keeps an alias named claude from expanding while this is read, and
    // `command cat` keeps a user's own cat out of the read. The pointer is data: every expansion is quoted, it is
    // never printed, and CLAUDE_CONFIG_DIR is set for the one command only.
    static let posixFunction = #"""
    # Switchboard: managed file, rewritten on install and removed on uninstall (contract I1).
    # `claude` runs as the account Switchboard's pointer names; a CLAUDE_CONFIG_DIR already set wins.
    function claude {
      if [ -n "${CLAUDE_CONFIG_DIR-}" ]; then
        command claude "$@"
        return
      fi
      local sb_pointer sb_dir sb_nl sb_cr sb_hint
      sb_pointer="$HOME/.switchboard/active-claude-config-dir"
      sb_hint="run 'command claude' to use your default login"
      if [ ! -e "$sb_pointer" ] && [ ! -L "$sb_pointer" ]; then
        command claude "$@"
        return
      fi
      if ! sb_dir=$(command cat -- "$sb_pointer" 2>/dev/null && printf x); then
        printf '%s\n' "switchboard: can't read $sb_pointer; $sb_hint." >&2
        return 1
      fi
      sb_dir=${sb_dir%x}
      sb_nl='
    '
      sb_cr=$(printf '\r')
      sb_dir=${sb_dir%"$sb_nl"}
      case $sb_dir in
        *[![:space:]]*) ;;
        *) command claude "$@"; return ;;
      esac
      case $sb_dir in
        /*) ;;
        *) sb_dir= ;;
      esac
      case $sb_dir in
        *"$sb_nl"*|*"$sb_cr"*) sb_dir= ;;
      esac
      if [ -z "$sb_dir" ]; then
        printf '%s\n' "switchboard: $sb_pointer doesn't hold one folder; $sb_hint." >&2
        return 1
      fi
      if [ ! -d "$sb_dir" ]; then
        printf '%s\n' "switchboard: the active account's folder is missing; $sb_hint." >&2
        return 1
      fi
      CLAUDE_CONFIG_DIR="$sb_dir" command claude "$@"
    }

    """#

    // fish 3.1 or later (`string collect --no-trim-newlines`); `env` runs the real claude, not this function.
    // [verify S8] fish isn't installed where this was built; its tests run only where it is.
    static let fishFunction = #"""
    # Switchboard: managed file, rewritten on install and removed on uninstall (contract I1).
    function claude --description 'Switchboard: run claude as the active account'
        if test -n "$CLAUDE_CONFIG_DIR"
            command claude $argv
            return $status
        end
        set -l pointer "$HOME/.switchboard/active-claude-config-dir"
        set -l hint "run 'command claude' to use your default login"
        if not test -e "$pointer"; and not test -L "$pointer"
            command claude $argv
            return $status
        end
        # The content is matched as read, sentinel included: `string` output gains newlines, so nothing is
        # rewritten before it is checked. A failed read prints no x, so it can't pass for System default.
        set -l raw (begin; command cat -- "$pointer" 2>/dev/null; and printf x; end | string collect -N)
        if not string match -qr 'x\z' -- "$raw"
            echo "switchboard: can't read $pointer; $hint." >&2
            return 1
        end
        if string match -qr '\A\s*x\z' -- "$raw"
            command claude $argv
            return $status
        end
        # Output is the whole match (which may hold the newline, so two lines) then the group: the group is last.
        set -l found (string match -r '\A(/[^\r\n]*)\n?x\z' -- "$raw")
        if test (count $found) -lt 2
            echo "switchboard: $pointer doesn't hold one folder; $hint." >&2
            return 1
        end
        set -l dir $found[-1]
        if not test -d "$dir"
            echo "switchboard: the active account's folder is missing; $hint." >&2
            return 1
        end
        env CLAUDE_CONFIG_DIR="$dir" claude $argv
    end

    """#
}
