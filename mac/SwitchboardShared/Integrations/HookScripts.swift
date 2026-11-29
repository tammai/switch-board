// Scripts Claude Code runs (contract I3, I4). Only /bin/sh and base macOS tools: plutil reads the payload from
// stdin and writes the JSON, so no value is cut out with a pattern, and the payload itself never touches disk.
// Neither prints on its own or changes Claude's flow; a symlinked folder of theirs is never written through.
enum HookScripts {
    static let statusLineWrapper = #"""
    #!/bin/sh
    # Switchboard statusLine wrapper: managed file (contract I3). Records rate_limits for this config dir at most
    # every 15 s, then runs your own statusLine command ($1) with the same input; its output and status are ours.
    # A closed stdin would let the read below get its own pipe as fd 0 and wait on itself forever.
    [ -e /dev/fd/0 ] || exec </dev/null
    sb_input=$(/bin/cat 2>/dev/null; printf x)
    sb_input=${sb_input%x}
    sb_tmp=
    trap '[ -z "$sb_tmp" ] || /bin/rm -f "$sb_tmp"; exit 1' HUP INT TERM

    sb_trim() {
      sb_path=$1
      while [ "${#sb_path}" -gt 1 ] && [ "${sb_path%/}" != "$sb_path" ]; do sb_path=${sb_path%/}; done
      printf '%s' "$sb_path"
    }

    sb_plutil() {
      printf '%s' "$sb_input" | /usr/bin/plutil "$@" -
    }

    sb_record() {
      case $sb_input in *'"rate_limits"'*) ;; *) return 0 ;; esac
      [ "$(sb_plutil -type rate_limits)" = dictionary ] || return 0
      sb_limits=$(sb_plutil -extract rate_limits json -o -) || return 0
      if [ -n "${CLAUDE_CONFIG_DIR:-}" ]; then
        sb_dir=$(sb_trim "$CLAUDE_CONFIG_DIR")
      else
        sb_dir=$(sb_trim "$HOME")/.claude
      fi
      sb_key=$(printf '%s' "$sb_dir" | /usr/bin/shasum -a 256) || return 0
      sb_key=$(printf '%.16s' "$sb_key")
      sb_folder=$HOME/.switchboard/usage
      [ ! -L "$HOME/.switchboard" ] && [ ! -L "$sb_folder" ] || return 0
      sb_file=$sb_folder/$sb_key.json
      sb_now=$(/bin/date +%s) || return 0
      if [ -f "$sb_file" ]; then
        sb_then=$(/usr/bin/stat -f %m "$sb_file") || return 0
        if [ "$sb_now" -ge "$sb_then" ] && [ $((sb_now - sb_then)) -lt 15 ]; then return 0; fi
      fi
      /bin/mkdir -p "$sb_folder" && /bin/chmod 700 "$sb_folder" || return 0
      sb_tmp=$(/usr/bin/mktemp "$sb_folder/.$sb_key.json.sbtmp-XXXXXX") || return 0
      if printf '{"version":1}' > "$sb_tmp" &&
        /usr/bin/plutil -insert configDir -string "$sb_dir" "$sb_tmp" &&
        /usr/bin/plutil -insert writtenAt -integer "$sb_now" "$sb_tmp" &&
        /usr/bin/plutil -insert rate_limits -json "$sb_limits" "$sb_tmp" &&
        /bin/chmod 600 "$sb_tmp" && /bin/mv -f "$sb_tmp" "$sb_file"; then
        sb_tmp=
        return 0
      fi
      /bin/rm -f "$sb_tmp"
      sb_tmp=
    }

    sb_record </dev/null >/dev/null 2>&1
    if [ -n "${1-}" ]; then
      printf '%s' "$sb_input" | /bin/sh -c "$1"
      exit
    fi
    exit 0

    """#

    // LC_ALL=C makes `${#x}` count bytes and `[A-Za-z]` mean ASCII; nothing this script runs prints for the user.
    static let sessionHook = #"""
    #!/bin/sh
    # Switchboard session hook: managed file (contract I4). Records this session's state in
    # ~/.switchboard/sessions/<session id>.json. It never prints and always exits 0, so it can't block Claude.
    LC_ALL=C
    export LC_ALL
    sb_nl='
    '
    [ -e /dev/fd/0 ] || exec </dev/null
    sb_payload=$(/bin/cat 2>/dev/null; printf x)
    sb_payload=${sb_payload%x}
    sb_tmp=
    trap '[ -z "$sb_tmp" ] || /bin/rm -f "$sb_tmp"; exit 0' HUP INT TERM

    sb_plutil() {
      printf '%s' "$sb_payload" | /usr/bin/plutil "$@" -
    }

    # Sets sb_value to a string field exactly as plutil reads it (its raw output adds one newline).
    sb_string() {
      [ "$(sb_plutil -type "$1")" = string ] || return 1
      sb_value=$(sb_plutil -extract "$1" raw -o - && printf x) || return 1
      sb_value=${sb_value%x}
      sb_value=${sb_value%"$sb_nl"}
    }

    sb_put() {
      [ -z "$3" ] || /usr/bin/plutil -insert "$1" "$2" "$3" "$sb_tmp"
    }

    sb_main() {
      sb_string session_id || return
      sb_id=$sb_value
      case $sb_id in ''|*[!A-Za-z0-9_-]*) return ;; esac
      [ "${#sb_id}" -le 128 ] || return
      sb_string hook_event_name || return
      case $sb_value in
        SessionStart|Stop) sb_state=idle ;;
        UserPromptSubmit) sb_state=working ;;
        Notification) sb_state=needs_you ;;
        SessionEnd) sb_state= ;;
        *) return ;;
      esac
      sb_event=$sb_value
      sb_folder=$HOME/.switchboard/sessions
      [ ! -L "$HOME/.switchboard" ] && [ ! -L "$sb_folder" ] || return
      sb_file=$sb_folder/$sb_id.json
      if [ -z "$sb_state" ]; then
        /bin/rm -f "$sb_file"
        return
      fi
      /bin/mkdir -p "$sb_folder" && /bin/chmod 700 "$sb_folder" || return
      sb_now=$(/bin/date +%s) || return
      sb_cwd=
      if sb_string cwd; then sb_cwd=$sb_value; fi
      sb_transcript=
      if sb_string transcript_path; then sb_transcript=$sb_value; fi
      sb_started=
      if [ -f "$sb_file" ] && [ "$(/usr/bin/plutil -type startedAt "$sb_file")" = integer ]; then
        sb_started=$(/usr/bin/plutil -extract startedAt raw -o - "$sb_file") || sb_started=
      elif [ "$sb_event" = SessionStart ]; then
        sb_started=$sb_now
      fi
      case $sb_started in *[!0-9]*) sb_started= ;; esac
      sb_pid=$PPID
      sb_tty=$(/bin/ps -o tty= -p "$sb_pid" | /usr/bin/tr -d ' ') || sb_tty=
      case $sb_tty in ''|'??'|*[!A-Za-z0-9]*) sb_tty= ;; esac
      sb_tmp=$(/usr/bin/mktemp "$sb_folder/.hook.sbtmp-XXXXXX") || return
      printf '{"version":1}' > "$sb_tmp" &&
        sb_put sessionId -string "$sb_id" && sb_put event -string "$sb_event" &&
        sb_put state -string "$sb_state" && sb_put updatedAt -integer "$sb_now" &&
        sb_put startedAt -integer "$sb_started" && sb_put cwd -string "$sb_cwd" &&
        sb_put transcriptPath -string "$sb_transcript" && sb_put configDir -string "${CLAUDE_CONFIG_DIR:-}" &&
        sb_put claudePid -integer "$sb_pid" && sb_put tty -string "$sb_tty" &&
        /bin/chmod 600 "$sb_tmp" && /bin/mv -f "$sb_tmp" "$sb_file" && sb_tmp=
    }

    sb_main >/dev/null 2>&1
    [ -z "$sb_tmp" ] || /bin/rm -f "$sb_tmp" 2>/dev/null
    exit 0

    """#
}
