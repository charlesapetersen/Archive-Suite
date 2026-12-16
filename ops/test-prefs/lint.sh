#!/bin/bash
# lint.sh — W52.suite-test-userdefaults-cleanup: tests open throwaway UserDefaults only through
# ThrowawayDefaults, which keeps each suite in a temporary folder instead of ~/Library/Preferences.
#
# A suite named by a plain string ("Foo-\(UUID())") leaves a plist in Preferences for good:
# removePersistentDomain(forName:) empties it, and cfprefsd writes the empty domain back out after the
# test lets go (sweep.sh explains). Checked, in the test folders of every app and package:
#   * no `UserDefaults(suiteName: "…")` with a string literal;
#   * a file that opens `UserDefaults(suiteName:` also uses `ThrowawayDefaults.`;
#   * every copy of ThrowawayDefaults.swift is identical.
# VisionOCRKit's test runner keeps its own named domain and clears it itself (Tests/main.swift).
#
# Usage: lint.sh [--root DIR] · Exit: 0 = clean · 1 = findings
set -uo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
[ "${1:-}" = "--root" ] && root="$2"
cd "$root" || exit 2
dirs=(ArchiveReader/macOS/Tests ArchiveNotes/macOS/Tests ArchiveProcessor/macOS/Tests
      ArchiveProcessor/ArchiveCaptureiOS/HostTests packages/ArchiveCore/Tests)
bad=0
while IFS= read -r -d '' f; do
  case "$f" in */ThrowawayDefaults.swift) continue ;; esac
  if grep -n -E 'UserDefaults\(suiteName: *"' "$f" >/dev/null; then
    grep -n -E 'UserDefaults\(suiteName: *"' "$f" | sed "s|^|  literal suite name: $f:|"; bad=1
  fi
  if grep -q 'UserDefaults(suiteName:' "$f" && ! grep -q 'ThrowawayDefaults\.' "$f"; then
    echo "  opens UserDefaults(suiteName:) without ThrowawayDefaults: $f"; bad=1
  fi
done < <(find "${dirs[@]}" -name '*.swift' -print0 2>/dev/null)
copies=()
while IFS= read -r -d '' f; do copies+=("$f"); done < <(find "${dirs[@]}" -name ThrowawayDefaults.swift -print0 2>/dev/null)
for f in "${copies[@]:1}"; do
  cmp -s "${copies[0]}" "$f" || { echo "  ThrowawayDefaults.swift differs: $f vs ${copies[0]}"; bad=1; }
done
if [ "$bad" = 0 ]; then echo "test-prefs lint: clean (${#copies[@]} ThrowawayDefaults copies)"; else echo "test-prefs lint: FAIL"; fi
exit "$bad"
