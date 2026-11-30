#!/bin/sh
# No network. Settings supplies a sign-in status file. The message journey supplies a private clock and call log.
set -eu
if [ "${3:-}" = login ] && [ "${4:-}" = status ]; then
    [ "$(/bin/cat "$APUITEST_CODEX_STATUS_FILE")" = signed-in ] || {
        echo 'Not logged in' >&2
        exit 1
    }
    echo 'Logged in using ChatGPT'
    exit 0
fi
cd "$AP_MESSAGE_CLI_DIR"
/bin/cat >/dev/null
now=$(/bin/date +%s)
if [ ! -f reset ]; then
    echo "$((now + 90))" > reset
fi
reset=$(/bin/cat reset)
echo "$now" >> cli-calls
if [ "$now" -lt "$reset" ]; then
    echo "Error: usage limit reached|$reset" >&2
    exit 1
fi
printf 'A synthetic archival page.\n'
