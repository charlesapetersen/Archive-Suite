#!/bin/bash
# sweep.sh — W52.suite-test-userdefaults-cleanup (owner, 2026-12-14): delete the throwaway preference
# files Archive Suite test runs leave in ~/Library/Preferences.
#
# Why: `removePersistentDomain(forName:)` empties a suite but cfprefsd writes it back out as a 42-byte
# `{}` plist once the process lets go (measured 2026-12-16: every one came back), so each test run left
# files behind. 5,611 of them wedged cfprefsd with EMFILE ("Too many open files") and broke Xcode's and
# Office's preferences. Test bundles and the Processor's test drivers now use ThrowawayDefaults (a suite in
# a temporary folder) and leave nothing (W52.suite-test-userdefaults-drivers); this catches what is left:
# script-launched scratch domains, other tools' removed domains and old runs' leftovers.
#
# A file is deleted when its name (without .plist) matches a line of throwaway-domains.txt, or when the
# name holds a UUID and the file is an empty dictionary (a removed domain, whoever made it). Files
# younger than --min-age minutes (default 30) are left, so a test running in another worker keeps its own.
#
# Usage: sweep.sh [--dry-run] [--min-age MINUTES] [--dir DIR]
# Exit: 0 = done (prints how many it removed) · 2 = bad input
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
dir="$HOME/Library/Preferences"; min_age=30; dry=0
while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) dry=1 ;;
    --min-age) min_age="${2:-}"; shift ;;
    --dir) dir="${2:-}"; shift ;;
    -h|--help) sed -n '2,17p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "sweep.sh: unknown argument '$1'" >&2; exit 2 ;;
  esac
  shift
done
case "$min_age" in ''|*[!0-9]*) echo "sweep.sh: --min-age wants whole minutes" >&2; exit 2 ;; esac
[ -d "$dir" ] || { echo "sweep.sh: no folder $dir" >&2; exit 2; }

uuid='[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}'
alts=""
while IFS= read -r line || [ -n "$line" ]; do
  case "$line" in ''|'#'*) continue ;; esac
  line="${line//U/$uuid}"; line="${line//N/[0-9]+}"
  alts="${alts:+$alts|}($line)"
done < "$here/throwaway-domains.txt"
[ -n "$alts" ] || { echo "sweep.sh: throwaway-domains.txt has no patterns" >&2; exit 2; }
listed="^($alts)\$"

removed=0; kept_young=0
while IFS= read -r -d '' file; do
  stem="$(basename "$file" .plist)"
  if [[ "$stem" =~ $listed ]]; then :
  elif [[ "$stem" =~ $uuid ]] && [ "$(plutil -convert json -o - -- "$file" 2>/dev/null)" = "{}" ]; then :
  else continue
  fi
  if [ "$min_age" -gt 0 ] && [ -n "$(find "$file" -mmin "-$min_age" -print 2>/dev/null)" ]; then kept_young=$((kept_young + 1)); continue; fi
  if [ "$dry" = 1 ]; then echo "would remove $stem.plist"; else rm -f -- "$file"; fi
  removed=$((removed + 1))
done < <(find "$dir" -maxdepth 1 -type f -name '*.plist' -print0)

verb=$([ "$dry" = 1 ] && echo "would remove" || echo "removed")
echo "test-prefs sweep: $verb $removed throwaway preference file(s) in $dir; left $kept_young younger than $min_age min"
