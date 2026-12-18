#!/bin/bash
# W49.proc-local-model-supervisor: every app-managed local model is started, kept and stopped by
# LocalModels/LocalModelSupervisor.swift, so two large models are never loaded at once. Fails, naming the line, when a
# production source starts a child process outside the reviewed files, runs a binary through LocalAgentClient outside
# the reviewed callers, names the managed Python/MLX runtime or its worker outside the supervisor, makes a second
# supervisor, or bundles another Python worker. Test drivers and contracts (DEBUG-only, *TestDriver.swift /
# *Contract.swift) are skipped. Out of scope: those DEBUG-only drivers and contracts, which launch processes on purpose,
# and `packages/VisionOCRKit`, which starts its own reading processes outside the app's sources. Pure shell, $0, instant.
# Also run by scripts/test-local-models.sh.
#
# `--self-test` plants, in a scratch copy, a `SearchableArchival.run` of python3 in an unlisted file and a bare `run(`
# from an unlisted `extension SearchableArchival`, and demands the check fail on each (W49.proc-seam-checks-1202).
set -uo pipefail
script="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
if [ "${1:-}" = "--self-test" ]; then
    tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
    cp -R "$(dirname "$script")/../macOS/Sources/ArchiveProcessor" "$tmp/" || exit 2
    LOCAL_MODEL_SEAM_ROOT="$tmp/ArchiveProcessor" bash "$script" >/dev/null || { echo "✗ self-test: clean copy does not pass"; exit 1; }
    printf 'func plantedServer(_ module: String, _ b: PDFChildBudget) throws {\n    _ = try SearchableArchival.run(URL(fileURLWithPath: "/usr/bin/python3"), ["-m", module], budget: b)\n}\n' \
        > "$tmp/ArchiveProcessor/PlantedServer.swift"
    if LOCAL_MODEL_SEAM_ROOT="$tmp/ArchiveProcessor" bash "$script" >/dev/null; then echo "✗ self-test: an unlisted SearchableArchival.run caller passed"; exit 1; fi
    printf 'extension SearchableArchival {\n    static func planted(_ b: PDFChildBudget) throws { _ = try run(URL(fileURLWithPath: "/usr/bin/python3"), [], budget: b) }\n}\n' \
        > "$tmp/ArchiveProcessor/PlantedServer.swift"
    if LOCAL_MODEL_SEAM_ROOT="$tmp/ArchiveProcessor" bash "$script" >/dev/null; then echo "✗ self-test: an unlisted SearchableArchival extension passed"; exit 1; fi
    rm "$tmp/ArchiveProcessor/PlantedServer.swift"
    note_links="$tmp/ArchiveProcessor/OCR/TextLayerNoteLinkTests.swift"
    grep -F 'let json = try SearchableArchival.run(qpdf' "$note_links" > "$tmp/duplicate" || exit 2
    cat "$tmp/duplicate" >> "$note_links"
    if LOCAL_MODEL_SEAM_ROOT="$tmp/ArchiveProcessor" bash "$script" >/dev/null; then echo "✗ self-test: a duplicate fixture process call passed"; exit 1; fi
    echo "✓ local-model seam self-test: catches an unlisted caller, extension and duplicate fixture call"; exit 0
fi
cd "${LOCAL_MODEL_SEAM_ROOT:-$(dirname "$script")/../macOS/Sources/ArchiveProcessor}" || exit 2
seam="LocalModels/LocalModelSupervisor.swift"
files=()
while IFS= read -r -d '' f; do files+=("$f"); done < <(find . -name '*.swift' ! -name '*TestDriver.swift' \
    ! -name '*Contract.swift' ! -path "./$seam" -print0 | sort -z)
status=0
# Code lines only: a // or /// comment may name these freely.
code() { grep -HnE "$1" "${files[@]}" | grep -vE '^\./[^:]+:[0-9]+:\s*//' || true; }
fail() { echo "FAIL $1"; echo "$2" | sed 's/^/  /'; status=1; }

# 1. A child process is made only where it was reviewed: adb/iproxy, qpdf (SearchableArchival, and Scanned PDFs mode's
#    spread splice, which launches only `CompressedPage.qpdf`), the agent CLIs, and the supervisor.
hits=$(code '(^|[^A-Za-z0-9_])Process(\(\)|\.run\()|:[[:space:]]*Process[[:space:]]*=|NSTask|posix_spawn|(^|[^A-Za-z0-9_.])system\(' | grep -vE '^\./(Net/USBBridge|OCR/SearchableArchival|OCR/ScannedPDF/ScannedPDFSpreads|OCR/LocalAgentClient)\.swift:' || true)
[ -n "$hits" ] && fail "a child process is started outside the reviewed files (a model server goes through $seam):" "$hits"

# 2. Match the runner name even if its arguments start on another line. For Codex, allow one occurrence
#    each of the reviewed sign-in probe and document-break request, using the resolved Codex path.
codex_login='let run = await LocalAgentClient.runAsync(binaryPath: binaryPath, args: Self.authOptions + ["login", "status"],'
codex_request='let run = await LocalAgentClient.runAsync(binaryPath: binaryPath, args: args, stdinText: request.prompt,'
hits=$(code '(^|[^[:alnum:]_])(runAsync|runProcess)([^[:alnum:]_]|$)' \
       | grep -vE '^\./(OCR/LocalAgentClient|OCR/ClaudeCLIUsage|OCR/LocalAgentValidator|Segmentation/WindowTransports)\.swift:' \
       | awk -v login="$codex_login" -v request="$codex_request" '
           {
               call = $0
               if (sub(/^\.\/Segmentation\/CodexWindowTransport\.swift:[0-9]+:[[:space:]]*/, "", call) &&
                   (call == login || call == request) && ++seen[call] == 1) next
               print
           }')
[ -n "$hits" ] && fail "a binary is run through LocalAgentClient outside its reviewed callers (models go through $seam):" "$hits"

# 2b. SearchableArchival.run launches whatever URL it is given, so, as for LocalAgentClient, only reviewed callers may
#     reach it: its own file, and PDFNoteLinkWriter's qpdf note-link patch and read. An extension of the type elsewhere
#     could call it unqualified, so one outside those files fails too. The Debug-only note-link fixture may
#     also run qpdf to compare PDF streams before and after linking.
fixture_list='let json = try SearchableArchival.run(qpdf, ["--json=2", "--json-key=pages", pdf.path], budget: budget)'
fixture_stream='return try SearchableArchival.run(qpdf, [pdf.path, "--show-object=" + numbers, "--raw-stream-data"],'
hits=$(code 'SearchableArchival\.run[[:space:]]*\(|extension[[:space:]]+SearchableArchival([^[:alnum:]_]|$)' \
       | grep -vE '^\./(OCR/SearchableArchival|OCR/PDFNoteLinkWriter)\.swift:' \
       | awk -v list="$fixture_list" -v stream="$fixture_stream" '
           {
               call = $0
               if (sub(/^\.\/OCR\/TextLayerNoteLinkTests\.swift:[0-9]+:[[:space:]]*/, "", call) &&
                   (call == list || call == stream) && ++seen[call] == 1) next
               print
           }')
[ -n "$hits" ] && fail "SearchableArchival.run is reached outside its reviewed callers (it runs any binary; qpdf only):" "$hits"

# 3. The managed runtime and its worker are named only by the supervisor: its interpreter, uv, the worker script, a
#    model server's module started by argument, and the worker's environment.
hits=$(code 'bin/python|uv-aarch64|--managed-python|LocalModelWorker|"-m",[[:space:]]*"mlx|ARCHIVE_MODEL_(SECRET|REPO|REVISION|PORT)|"HF_HOME"|UV_PYTHON_INSTALL_DIR')
[ -n "$hits" ] && fail "the managed Python/MLX runtime is named outside $seam:" "$hits"

# 4. One supervisor: nothing else makes one (its initialiser is private; the contracts use forTest).
hits=$(code 'LocalModelSupervisor\.forTest\(|LocalModelSupervisor\(')
[ -n "$hits" ] && fail "a second LocalModelSupervisor is made outside the test contracts:" "$hits"
grep -qE '^    private init\(' "$seam" || fail "$seam's initialiser is not private" "$seam"
[ "$(grep -cE 'static let shared' "$seam")" = 1 ] || fail "$seam has no single shared supervisor" "$seam"

# 5. The supervisor's worker is the only Python bundled with the app.
hits=$(find . -name '*.py' ! -path './LocalModels/LocalModelWorker.py')
[ -n "$hits" ] && fail "a Python file besides LocalModels/LocalModelWorker.py is in the app's sources:" "$hits"

[ $status = 0 ] && echo "PASS every app-managed local model goes through $seam"
exit $status
