#!/bin/bash
# launch.sh — Archive Suite dispatcher.
# Delegates to one app's own launch.sh (build-if-stale, relaunch-if-stale, then launch).
#
# Usage:  ./launch.sh reader [--debug]
#         ./launch.sh processor [--release]
#         ./launch.sh notes [--release]
# Run from anywhere; it cd's to its own directory = repo root.
set -uo pipefail
cd "$(dirname "$0")"

case "${1:-}" in
  reader|r|ArchiveReader)        dir="ArchiveReader" ;;
  processor|p|ArchiveProcessor)  dir="ArchiveProcessor" ;;
  notes|n|ArchiveNotes)          dir="ArchiveNotes" ;;
  *)
    echo "Archive Suite launcher"
    echo "Usage:"
    echo "  ./launch.sh reader [--debug]        # defaults to Release"
    echo "  ./launch.sh processor [--release]   # defaults to Debug"
    echo "  ./launch.sh notes [--release]       # defaults to Debug"
    exit 2 ;;
esac

if [ ! -x "./$dir/launch.sh" ]; then
  echo "✗ ./$dir/launch.sh not found or not executable."
  exit 1
fi
echo "→ Archive Suite: launching $dir …"
shift
exec "./$dir/launch.sh" "$@"
