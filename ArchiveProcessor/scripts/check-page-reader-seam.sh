#!/bin/bash
# W42.int-s2: every page reading goes through PageReaders.reader (OCR/PageReaders.swift). Fails, naming the line, when
# a production source calls a client's `ocr(` itself or builds a page-reading client outside that file. Test drivers
# and contracts (DEBUG-only, *TestDriver.swift / *Contract.swift) drive clients directly on purpose and are skipped.
# A property named `ocr` that is compared or coalesced (`.ocr ==`, `.ocr !=`, `.ocr ??`; the manual-review page status)
# is a read of a value, not of a page, and is not a hit (W49.proc-seam-checks-1202).
# `--self-test` plants a real `client.ocr(` call and a property comparison in a scratch copy and demands the check fail
# on the first and pass the second. Pure shell, $0, instant. Also run by scripts/test-page-reader.sh.
set -uo pipefail
script="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
if [ "${1:-}" = "--self-test" ]; then
    tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
    cp -R "$(dirname "$script")/../macOS/Sources/ArchiveProcessor" "$tmp/" || exit 2
    PAGE_READER_SEAM_ROOT="$tmp/ArchiveProcessor" bash "$script" >/dev/null || { echo "✗ self-test: clean copy does not pass"; exit 1; }
    printf 'struct PlantedStatus { var ocr: Int; var hint: Int? }\nfunc planted(_ s: PlantedStatus) -> Bool { s.ocr == 1 || s.ocr != 2 || s.hint.ocr ?? 0 > 0 }\n' \
        > "$tmp/ArchiveProcessor/PlantedStatus.swift"
    PAGE_READER_SEAM_ROOT="$tmp/ArchiveProcessor" bash "$script" >/dev/null || { echo "✗ self-test: an ocr property comparison failed the check"; exit 1; }
    printf 'func plantedRead(client: VisionReader, url: URL) async throws { _ = try await client.ocr(imageURL: url) }\n' \
        > "$tmp/ArchiveProcessor/PlantedRead.swift"
    if PAGE_READER_SEAM_ROOT="$tmp/ArchiveProcessor" bash "$script" >/dev/null; then echo "✗ self-test: a client.ocr( call passed"; exit 1; fi
    rm "$tmp/ArchiveProcessor/PlantedRead.swift"
    recovery="$tmp/ArchiveProcessor/OCR/TextLayerCatalogueRecoveryTests.swift"
    grep -F 'let reread = try await VisionClient' "$recovery" > "$tmp/duplicate" || exit 2
    cat "$tmp/duplicate" >> "$recovery"
    if PAGE_READER_SEAM_ROOT="$tmp/ArchiveProcessor" bash "$script" >/dev/null; then echo "✗ self-test: a duplicate fixture read passed"; exit 1; fi
    echo "✓ page-reader seam self-test: catches direct and duplicate reads, passes an ocr property comparison"; exit 0
fi
cd "${PAGE_READER_SEAM_ROOT:-$(dirname "$script")/../macOS/Sources/ArchiveProcessor}" || exit 2
seam="OCR/PageReaders.swift"
# This Debug-only fixture rereads a scratch crop to check which half of a facing-page scan survived.
fixture_read='let reread = try await VisionClient(settings: .default).ocr(imageURL: imageURL).text?.uppercased() ?? ""'
files=$(find . -name '*.swift' ! -name '*TestDriver.swift' ! -name '*Contract.swift' ! -path "./$seam" | sort)
# A call of a client's ocr (not its definition), or a page-reading client made outside the seam: VisionClient and
# the direct-provider clients are page readers only, so constructing one anywhere else reads around the protocol.
# `x.ocr` with or without its call (a method reference; not the `.ocr` phase case or an `ap.ocr.` identifier), and an
# unqualified `ocr(imageURL:` (a call from inside an extension of a client).
hits=$(grep -nE '[A-Za-z0-9_)]\.ocr([^A-Za-z0-9_.]|$)|^\s*\.ocr\(|(^|[^.A-Za-z_])ocr\(imageURL:|(^|[^A-Za-z])(VisionClient|AnthropicClient|GeminiClient|MistralClient)\(' $files \
       | grep -vE '^\./[^:]+:[0-9]+:\s*(///|//)' | grep -v 'func ocr(' \
       | awk -v fixture="$fixture_read" '
           {
               call = $0
               if (sub(/^\.\/OCR\/TextLayerCatalogueRecoveryTests\.swift:[0-9]+:[[:space:]]*/, "", call) &&
                   call == fixture && ++seen == 1) next
               print
           }')
# Drop a hit whose every `.ocr` is a compared or coalesced property: blank those uses and test the line again.
hits=$(printf '%s\n' "$hits" | while IFS= read -r h; do
    [ -n "$h" ] || continue
    body="${h#*:*:}"
    rest=$(printf '%s\n' "$body" | sed -E 's/\.ocr[[:space:]]*(==|!=|\?\?)/._prop_ \1/g')
    printf '%s\n' "$rest" | grep -qE '[A-Za-z0-9_)]\.ocr([^A-Za-z0-9_.]|$)|^\s*\.ocr\(|(^|[^.A-Za-z_])ocr\(imageURL:|(^|[^A-Za-z])(VisionClient|AnthropicClient|GeminiClient|MistralClient)\(' \
        && printf '%s\n' "$h"
done)
status=0
if [ -n "$hits" ]; then
    echo "FAIL a page is read around PageReaders.reader (use it, or add the reader there):"
    echo "$hits" | sed 's/^/  /'
    status=1
fi
# Every LLMProvider case has its reader. The compiler already holds the switch exhaustive; this also catches a
# `default:` added to it, which would let a new provider fall to another's reader.
cases=$(sed -n '/^enum LLMProvider/,/^}/p' Models/ProviderModels.swift | grep -oE '^    case [a-zA-Z]+' | awk '{print $2}')
for c in $cases; do
    grep -qE "case \.$c[:,]" "$seam" || { echo "FAIL LLMProvider.$c has no reader in $seam"; status=1; }
done
grep -qE '^\s*default\s*:' "$seam" && { echo "FAIL a default: in $seam lets a provider skip its own reader"; status=1; }
[ $status = 0 ] && echo "PASS every page reading goes through PageReaders ($(echo "$cases" | wc -l | tr -d ' ') providers)"
exit $status
