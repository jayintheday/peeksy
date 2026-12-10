#!/bin/sh
# Observe Antigravity (agy CLI / app) without supplying hook decisions or
# injecting steps. Always emit `{}` on stdout and exit 0 so Antigravity
# proceeds under its own policy even when Peeksy is down.
SOCK="${PEEKSY_SOCK:-$HOME/Library/Application Support/Peeksy/hook.sock}"
if [ ! -S "$SOCK" ]; then
    printf '{}'
    exit 0
fi

PAYLOAD=$(cat 2>/dev/null) || { printf '{}'; exit 0; }
if [ -z "$PAYLOAD" ]; then
    printf '{}'
    exit 0
fi

# Command hooks run via `sh -c`. Walk up to the `agy` process to record its
# real PID and terminal TTY for click-to-focus and liveness tracking.
PID=$PPID
CURRENT=$PPID
TTY="?"
DEDICATED=false
DEPTH=0
while [ "$CURRENT" -gt 1 ] 2>/dev/null && [ "$DEPTH" -lt 12 ]; do
    RECORD=$(ps -p "$CURRENT" -o ppid=,tty=,comm= 2>/dev/null) || break
    read -r PARENT TERM COMM <<EOF
$RECORD
EOF
    case "${COMM##*/}" in
        agy)
            PID=$CURRENT
            case "$TERM" in ttys[0-9]*) TTY=$TERM; DEDICATED=true ;; esac
            ARGS=$(ps -p "$CURRENT" -o args= 2>/dev/null)
            # Server/daemon subcommands are not single-session terminal heartbeats.
            case "$ARGS" in *" acp"*|*" remote-control"*|*" mic-serve"*) DEDICATED=false ;; esac
            break ;;
    esac
    CURRENT=$PARENT
    DEPTH=$((DEPTH + 1))
done

case "$PID" in ''|*[!0-9]*) printf '{}'; exit 0 ;; esac
case "$TTY" in *[!a-zA-Z0-9]*) TTY="?" ;; esac
REST=$(printf '%s' "$PAYLOAD" | sed 's/^[[:space:]]*//')
case "$REST" in \{*) REST=${REST#\{} ;; *) printf '{}'; exit 0 ;; esac
META="\"_meta\":{\"pid\":$PID,\"tty\":\"$TTY\",\"dedicated_process\":$DEDICATED}"
case "$REST" in \}*) ENVELOPE="{$META}" ;; *) ENVELOPE="{$META,$REST" ;; esac

printf '%s' "$ENVELOPE" | curl -s --unix-socket "$SOCK" \
    --connect-timeout 0.2 --max-time 0.25 \
    -X POST -H 'Content-Type: application/json' --data-binary @- \
    http://peeksy/v1/event/antigravity >/dev/null 2>&1

printf '{}'
exit 0
