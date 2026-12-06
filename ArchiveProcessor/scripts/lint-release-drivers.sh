#!/usr/bin/env bash
# Check that Processor app-target test files sit wholly inside #if DEBUG and
# that they contain only the file-scope types pinned in release-driver-allowlist.txt.
# New suites belong in ArchiveProcessorTests. Run --self-test to exercise the gate.
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
app_root="${PROCESSOR_LINT_ROOT:-$(dirname "$script_dir")}"
allowlist="${PROCESSOR_DRIVER_ALLOWLIST:-$app_root/scripts/release-driver-allowlist.txt}"

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
swiftc="$(xcrun --find swiftc)"
host_lib="$(dirname "$swiftc")/../lib/swift/host"
# Use Xcode's SwiftParser so strings, macros and nested declarations are read as Swift.
"$swiftc" -sdk "$(xcrun --sdk macosx --show-sdk-path)" -module-cache-path "$tmp" -I "$host_lib" -L "$host_lib" \
  -Xlinker -rpath -Xlinker "$host_lib" "$script_dir/lint-release-driver-types.swift" -o "$tmp/lint"

if [ "${1:-}" != "--self-test" ]; then
  "$tmp/lint" "$app_root" "$allowlist"
  exit
fi

if ! baseline_output="$("$tmp/lint" "$app_root" "$allowlist")"; then
  echo '✗ self-test: the Processor sources must pass before running the fixtures'
  echo "$baseline_output"
  exit 1
fi

fixture="$tmp/driver fixtures"
relative="macOS/Sources/ArchiveProcessor"
sources="$fixture/$relative"
manifest="$fixture/allowlist.txt"
driver="$sources/ExistingTestDriver.swift"
mkdir -p "$sources"
printf '%s\t%s\n' "$relative/ExistingTestDriver.swift" 'ExistingTestDriver RetiredSuite' \
  "$relative/ExtensionsTest.swift" '-' \
  "$relative/RemovedTestDriver.swift" 'RemovedTestDriver' > "$manifest"
printf '#if DEBUG\nextension ExistingTestDriver {}\n#endif\n' > "$sources/ExtensionsTest.swift"

expect_pass() {
  local output
  if ! output="$("$tmp/lint" "$fixture" "$manifest")"; then
    echo "✗ self-test: $1 should pass"
    echo "$output"
    exit 1
  fi
}

expect_failure() {
  local output status
  status=0
  output="$("$tmp/lint" "$fixture" "$manifest")" || status=$?
  if [ "$status" -ne 1 ] || [[ "$output" != *"$2"* ]]; then
    echo "✗ self-test: $1 should fail with '$2' (exit $status)"
    echo "$output"
    exit 1
  fi
}

baseline() {
  printf '#if DEBUG\nenum ExistingTestDriver {}\n#endif\n' > "$driver"
}

printf '#if DEBUG\nenum ExistingTestDriver {}\nenum RetiredSuite {}\n#endif\n' > "$driver"
expect_pass 'pinned types'
cat > "$driver" <<'SWIFT'
#if DEBUG // Existing driver
enum ExistingTestDriver {
    #if os(macOS)
    struct NewNestedFixture {}
    #endif

    static func anotherCheck() {
        let sample = #"""
        }
        #endif
        enum NotADeclaration {}
        """#
        _ = sample
    }
}
/* enum CommentedOut {} */
#endif
SWIFT
expect_pass 'growth within a pinned type and removal of a pinned type or file'

printf '#if DEBUG\nenum ExistingTestDriver {}\nenum PlantedTestDriver {}\n#endif\n' > "$driver"
expect_failure 'new enum inside the allowlisted driver' 'new top-level test types: PlantedTestDriver'
printf '#if DEBUG\nenum ExistingTestDriver {}\n#if os(macOS)\n#else\n@MainActor\nprivate struct PlantedSuite {}\n#endif\n#endif\n' > "$driver"
expect_failure 'new struct inside a nested conditional branch' 'new top-level test types: PlantedSuite'
printf '#if DEBUG\nenum ExistingTestDriver {}\nprivate final class PlantedSuite {}\n#endif\n' > "$driver"
expect_failure 'new final class' 'new top-level test types: PlantedSuite'

guard_error='expected one unbroken #if DEBUG block'
printf '#if DEBUG\nenum ExistingTestDriver {}\n#endif\nenum PlantedTestDriver {}\n' > "$driver"
expect_failure 'unguarded growth after the guard' "$guard_error"
printf '#if DEBUG\nenum ExistingTestDriver {}\n#endif\nenum LeakedBetweenBlocks {}\n#if DEBUG\n#endif\n' > "$driver"
expect_failure 'split DEBUG blocks' "$guard_error"
printf '#if DEBUG\nenum ExistingTestDriver {}\n#else\nenum LeakedInElse {}\n#endif\n' > "$driver"
expect_failure 'outer #else in the DEBUG guard' "$guard_error"
printf '#if DEBUG || true\nenum ExistingTestDriver {}\n#endif\n' > "$driver"
expect_failure 'non-exact DEBUG guard' "$guard_error"
baseline

printf 'enum PlantedTestDriver {}\n' > "$sources/PlantedTestDriver.swift"
expect_failure 'unguarded driver' "$guard_error"
printf '#if DEBUG\nenum PlantedTestDriver {}\n' > "$sources/PlantedTestDriver.swift"
expect_failure 'unclosed driver guard' "$guard_error"
printf '#if DEBUG\nenum PlantedTestDriver {}\n#endif\n' > "$sources/PlantedTestDriver.swift"
expect_failure 'new guarded driver' 'new inline app-target test-only file'
rm "$sources/PlantedTestDriver.swift"

printf 'enum PlantedFixture {}\n' > "$sources/PlantedFixture.swift"
expect_failure 'unguarded fixture' "$guard_error"
rm "$sources/PlantedFixture.swift"
for name in PlantedTests PlantedHelper; do
  printf '#if DEBUG\nenum %s {}\n#endif\n' "$name" > "$sources/$name.swift"
  expect_failure "new guarded $name file" 'new inline app-target test-only file'
  rm "$sources/$name.swift"
done

echo '✓ release-driver lint self-test: allows pinned types, nested growth and removals, and rejects new top-level suites, broken guards and new inline test files'
