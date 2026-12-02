#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
package="$root/packages/ArchiveCore"
scratch="$root/build/migration-swift"

if [ "$#" -eq 1 ] && [ "$1" = build ]; then
    exec python3 "$root/ops/autonomous/heavy-run.py" run -- swift build --package-path "$package" \
        --scratch-path "$scratch" --product archive-migration -j 4
fi

bin_dir="$(swift build --package-path "$package" --scratch-path "$scratch" --show-bin-path)"
bin="$bin_dir/archive-migration"
if [ ! -x "$bin" ]; then
    echo "Migration command is not built. Run $0 build first." >&2
    exit 1
fi
case "${1:-}" in
    inventory|import|verify|containers) exec python3 "$root/ops/autonomous/heavy-run.py" run -- "$bin" "$@" ;;
esac
if [ "${1:-}" = propose-mapping ]; then
    previous=
    for argument in "$@"; do
        if [ "$previous" = --route ] && [[ "$argument" = local:* ]]; then
            exec python3 "$root/ops/autonomous/heavy-run.py" run -- "$bin" "$@"
        fi
        previous="$argument"
    done
fi
exec "$bin" "$@"
