#!/usr/bin/env bash
# lint-release-drivers.sh — every Processor test driver and headless contract compiles into Debug only (W40.a5),
# AND no NEW inline `*TestDriver` / `*ProofDriver` / `*Contract` file may be added inside the app target
# (owner, 2026-12-02 Neon review: enforce W49.proc-unit-test-target mechanically via release-driver-allowlist.txt).
#
# Each existing driver/contract file must open with `#if DEBUG` and close with `#endif`, and must be listed in
# `scripts/release-driver-allowlist.txt`. Deleting listed drivers as tests migrate to `ArchiveProcessorTests` always
# passes; adding a new inline driver in `ArchiveProcessor/macOS/Sources/` fails unless migrated to `ArchiveProcessorTests`.
#
# `--self-test` plants an unguarded driver, an unclosed driver, and a new `#if DEBUG` driver not in the allowlist
# in a scratch copy and demands the lint fail on all three. Health-gate step.
set -uo pipefail

APP_ROOT="${PROCESSOR_LINT_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
SRC="$APP_ROOT/macOS/Sources/ArchiveProcessor"
ALLOWLIST="${PROCESSOR_DRIVER_ALLOWLIST:-$APP_ROOT/scripts/release-driver-allowlist.txt}"

if [ "${1:-}" = "--self-test" ]; then
  tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
  mkdir -p "$tmp/macOS/Sources" "$tmp/scripts"
  cp -R "$SRC" "$tmp/macOS/Sources/" || exit 2
  cp "$ALLOWLIST" "$tmp/scripts/release-driver-allowlist.txt" || exit 2
  PROCESSOR_LINT_ROOT="$tmp" bash "$0" >/dev/null || { echo "✗ self-test: clean copy does not pass"; exit 1; }
  printf 'enum PlantedTestDriver {}\n' > "$tmp/macOS/Sources/ArchiveProcessor/PlantedTestDriver.swift"
  if PROCESSOR_LINT_ROOT="$tmp" bash "$0" >/dev/null; then echo "✗ self-test: unguarded driver passed"; exit 1; fi
  printf '#if DEBUG\nenum PlantedTestDriver {}\n' > "$tmp/macOS/Sources/ArchiveProcessor/PlantedTestDriver.swift"
  if PROCESSOR_LINT_ROOT="$tmp" bash "$0" >/dev/null; then echo "✗ self-test: unclosed guard passed"; exit 1; fi
  printf '#if DEBUG\nenum PlantedTestDriver {}\n#endif\n' > "$tmp/macOS/Sources/ArchiveProcessor/PlantedTestDriver.swift"
  if PROCESSOR_LINT_ROOT="$tmp" bash "$0" >/dev/null; then echo "✗ self-test: new unlisted #if DEBUG driver passed"; exit 1; fi
  echo "✓ release-driver lint self-test: catches unguarded, unclosed, and new unlisted inline drivers"; exit 0
fi

[ -d "$SRC" ] || { echo "✗ no Processor sources at $SRC"; exit 2; }
[ -f "$ALLOWLIST" ] || { echo "✗ missing driver allowlist at $ALLOWLIST"; exit 2; }
n=0; bad=0; new_unlisted=0
while IFS= read -r -d '' f; do
  n=$((n + 1))
  rel="${f#"$APP_ROOT"/}"
  first="$(head -n1 "$f")"
  last="$(grep -v '^[[:space:]]*$' "$f" | tail -n1)"
  case "$first" in '#if DEBUG'*) ;; *) echo "✗ $rel: first line is not #if DEBUG"; bad=$((bad + 1)); continue ;; esac
  if [ "$last" != "#endif" ]; then
    echo "✗ $rel: last line is not #endif"
    bad=$((bad + 1))
    continue
  fi
  if ! grep -qxF "$rel" "$ALLOWLIST"; then
    echo "✗ $rel: new inline app-target driver not in scripts/release-driver-allowlist.txt (write new tests in ArchiveProcessorTests instead)"
    new_unlisted=$((new_unlisted + 1))
  fi
done < <(find "$SRC" -name '*.swift' \( -name '*TestDriver.swift' -o -name '*ProofDriver.swift' -o -name '*Contract.swift' \) -print0)

[ "$n" -gt 0 ] || { echo "✗ found no driver files: the pattern no longer matches anything"; exit 1; }
[ "$bad" -eq 0 ] || { echo "✗ $bad of $n driver/contract files would compile into Release"; exit 1; }
[ "$new_unlisted" -eq 0 ] || { echo "✗ $new_unlisted new inline driver/contract file(s) added to app target; migrate tests to ArchiveProcessorTests"; exit 1; }
echo "✓ all $n Processor driver/contract files are Debug-only and allowlisted"
