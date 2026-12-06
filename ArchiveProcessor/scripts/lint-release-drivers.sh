#!/usr/bin/env bash
# lint-release-drivers.sh — every Processor test driver, headless contract and other test-only file compiles into
# Debug only (W40.a5), AND no NEW inline test-only file may be added inside the app target
# (owner, 2026-12-02 Neon review: enforce W49.proc-unit-test-target mechanically via release-driver-allowlist.txt).
#
# A file is checked when its name ends in one of the test-only suffixes (`*TestDriver`, `*ProofDriver`, `*Contract`,
# `*Tests`, `*Test`, `*Fixture`, `*Probe`, `*LiveDriver`) OR its first line is `#if DEBUG` (a whole-file guard,
# whatever the name; W49.proc-driver-lint-suffixes). Each must open with `#if DEBUG`, close with `#endif`, and be
# listed in `scripts/release-driver-allowlist.txt`. Deleting listed files as tests migrate to `ArchiveProcessorTests`
# always passes; adding a new one in `ArchiveProcessor/macOS/Sources/` fails unless migrated to `ArchiveProcessorTests`.
#
# `--self-test` plants an unguarded driver, an unclosed driver, a new `#if DEBUG` driver not in the allowlist, an
# unguarded `*Fixture`, a new guarded `*Tests` file and a new guarded file with an ordinary name in a scratch copy,
# and demands the lint fail on all six. Health-gate step.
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
  rm "$tmp/macOS/Sources/ArchiveProcessor/PlantedTestDriver.swift"
  printf 'enum PlantedFixture {}\n' > "$tmp/macOS/Sources/ArchiveProcessor/PlantedFixture.swift"
  if PROCESSOR_LINT_ROOT="$tmp" bash "$0" >/dev/null; then echo "✗ self-test: unguarded *Fixture passed"; exit 1; fi
  rm "$tmp/macOS/Sources/ArchiveProcessor/PlantedFixture.swift"
  printf '#if DEBUG\nenum PlantedTests {}\n#endif\n' > "$tmp/macOS/Sources/ArchiveProcessor/PlantedTests.swift"
  if PROCESSOR_LINT_ROOT="$tmp" bash "$0" >/dev/null; then echo "✗ self-test: new unlisted *Tests file passed"; exit 1; fi
  rm "$tmp/macOS/Sources/ArchiveProcessor/PlantedTests.swift"
  printf '#if DEBUG\nenum PlantedHelper {}\n#endif\n' > "$tmp/macOS/Sources/ArchiveProcessor/PlantedHelper.swift"
  if PROCESSOR_LINT_ROOT="$tmp" bash "$0" >/dev/null; then echo "✗ self-test: new unlisted whole-file #if DEBUG file passed"; exit 1; fi
  rm "$tmp/macOS/Sources/ArchiveProcessor/PlantedHelper.swift"
  first_allowed="$(grep -v '^[[:space:]]*#' "$ALLOWLIST" | grep -v '^[[:space:]]*$' | head -n1)"
  if [ -n "$first_allowed" ]; then
    printf '#if DEBUG\nenum A {}\n#endif\nenum LeakedBetweenBlocks {}\n#if DEBUG\nenum B {}\n#endif\n' > "$tmp/$first_allowed"
    if PROCESSOR_LINT_ROOT="$tmp" bash "$0" >/dev/null; then echo "✗ self-test: split #if DEBUG blocks passed"; exit 1; fi
    printf '#if DEBUG\nenum A {}\n#else\nenum LeakedInElse {}\n#endif\n' > "$tmp/$first_allowed"
    if PROCESSOR_LINT_ROOT="$tmp" bash "$0" >/dev/null; then echo "✗ self-test: top-level #else in #if DEBUG passed"; exit 1; fi
    printf '#if DEBUG || true\nenum LeakedOrTrue {}\n#endif\n' > "$tmp/$first_allowed"
    if PROCESSOR_LINT_ROOT="$tmp" bash "$0" >/dev/null; then echo "✗ self-test: #if DEBUG || true passed"; exit 1; fi
  fi
  echo "✓ release-driver lint self-test: catches unguarded, unclosed, split-guard, top-level #else, non-exact #if DEBUG, and new unlisted inline drivers, fixtures, tests and guarded files"; exit 0
fi

# Verify a Swift file is wrapped in one unbroken top-level `#if DEBUG ... #endif` block:
# - First non-blank line is exact `#if DEBUG` (with optional trailing // comment, no `||`/`&&`).
# - Nesting depth never drops to 0 before the last non-blank line `#endif`.
# - No `#else` or `#elseif` appears at depth 1 (which would compile into Release).
check_whole_file_debug_guard() {
  python3 - "$1" << 'PY'
import re, sys
path = sys.argv[1]
lines = open(path, encoding="utf-8", errors="replace").read().splitlines()
nonblank = [(i + 1, l) for i, l in enumerate(lines) if l.strip()]
if not nonblank:
    print("empty file"); sys.exit(1)
first_no, first_line = nonblank[0]
last_no, last_line = nonblank[-1]
def strip_line_comment(s: str) -> str:
    return re.sub(r"//.*$", "", s).strip()
if strip_line_comment(first_line) != "#if DEBUG":
    print(f"line {first_no}: first non-blank line is not exact '#if DEBUG'"); sys.exit(1)
if strip_line_comment(last_line) != "#endif":
    print(f"line {last_no}: last non-blank line is not '#endif'"); sys.exit(1)
depth = 0
in_block_comment = 0
for idx, (lineno, raw) in enumerate(nonblank):
    s = raw.strip()
    # Track /* ... */ block comments conservatively across lines
    if in_block_comment > 0:
        in_block_comment += s.count("/*") - s.count("*/")
        continue
    if s.startswith("/*"):
        in_block_comment += s.count("/*") - s.count("*/")
        continue
    code = strip_line_comment(s)
    if re.match(r"^#if\b", code):
        depth += 1
    elif re.match(r"^#(else|elseif)\b", code):
        if depth == 1:
            print(f"line {lineno}: top-level {code.split()[0]} inside #if DEBUG leaks into Release"); sys.exit(1)
    elif re.match(r"^#endif\b", code):
        depth -= 1
        if depth < 0:
            print(f"line {lineno}: unmatched #endif"); sys.exit(1)
        if depth == 0 and idx != len(nonblank) - 1:
            print(f"line {lineno}: #if DEBUG closed before end of file (Release-visible code may follow)"); sys.exit(1)
if depth != 0:
    print(f"unclosed #if block (remaining depth {depth})"); sys.exit(1)
PY
}

[ -d "$SRC" ] || { echo "✗ no Processor sources at $SRC"; exit 2; }
[ -f "$ALLOWLIST" ] || { echo "✗ missing driver allowlist at $ALLOWLIST"; exit 2; }
# Every file the rule covers: a test-only suffix, or a whole-file guard on line 1 whatever the name.
test_only_files() {
  local f
  while IFS= read -r -d '' f; do
    case "${f##*/}" in
      *TestDriver.swift|*ProofDriver.swift|*Contract.swift|*Tests.swift|*Test.swift|*Fixture.swift|*Probe.swift|*LiveDriver.swift)
        printf '%s\0' "$f" ;;
      *) case "$(head -n1 "$f")" in '#if DEBUG'*) printf '%s\0' "$f" ;; esac ;;
    esac
  done < <(find "$SRC" -name '*.swift' -print0)
}
n=0; bad=0; new_unlisted=0
while IFS= read -r -d '' f; do
  n=$((n + 1))
  rel="${f#"$APP_ROOT"/}"
  if ! err="$(check_whole_file_debug_guard "$f")"; then
    echo "✗ $rel: $err"
    bad=$((bad + 1))
    continue
  fi
  if ! grep -qxF "$rel" "$ALLOWLIST"; then
    echo "✗ $rel: new inline app-target test-only file not in scripts/release-driver-allowlist.txt (write new tests in ArchiveProcessorTests instead)"
    new_unlisted=$((new_unlisted + 1))
  fi
done < <(test_only_files)

[ "$n" -gt 0 ] || { echo "✗ found no test-only files: the pattern no longer matches anything"; exit 1; }
[ "$bad" -eq 0 ] || { echo "✗ $bad of $n test-only files would compile into Release"; exit 1; }
[ "$new_unlisted" -eq 0 ] || { echo "✗ $new_unlisted new inline test-only file(s) added to app target; migrate tests to ArchiveProcessorTests"; exit 1; }
echo "✓ all $n Processor test-only files are Debug-only and allowlisted"
