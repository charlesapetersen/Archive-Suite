#!/usr/bin/env bash
# Run the scratch capture fault harness off-screen under the suite's heavy lock.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
. "$HERE/require-unsandboxed.sh"
exec python3 "$HERE/capture-chaos.py" "$@"
