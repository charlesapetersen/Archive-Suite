#!/bin/bash
# Stage the signed Archive Suite command, desktop extension, and companion Skill.
# Usage: release/build-agent-tools.sh <version> <output-directory>
set -euo pipefail
umask 077

if [ "$#" != 2 ] || [[ ! "$1" =~ ^[0-9]+\.[0-9]+\.[0-9]+([-+][A-Za-z0-9.+-]+)?$ ]]; then
  echo "Usage: release/build-agent-tools.sh <version> <output-directory>" >&2
  exit 2
fi
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT/ops/autonomous/heavy-enter.sh"

VERSION="$1"
DEST="$2"
PACKAGE="$ROOT/packages/ArchiveSuiteCLI"
MCPB="${MCPB_COMMAND:-mcpb}"
IDENTITY="${SIGN_IDENTITY:-Archive Suite Dev}"
CERT="${MCPB_SIGN_CERT:-$HOME/.local/share/archive-suite-signing/cert.pem}"
KEY="${MCPB_SIGN_KEY:-$HOME/.local/share/archive-suite-signing/key.pem}"
command -v "$MCPB" >/dev/null || {
  echo "Install @anthropic-ai/mcpb@2.1.2 or set MCPB_COMMAND to its executable." >&2
  exit 1
}
[ -r "$CERT" ] && [ -r "$KEY" ] || {
  echo "MCPB signing needs a PEM certificate and key. Set MCPB_SIGN_CERT and MCPB_SIGN_KEY." >&2
  exit 1
}

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/bundle/server"
MANIFEST="$WORK/bundle/manifest.json"
cp "$ROOT/release/agent-tools/manifest.json" "$MANIFEST"
/usr/bin/plutil -replace version -string "$VERSION" "$MANIFEST"
"$MCPB" validate "$MANIFEST"

BUILD_ARGS=(--package-path "$PACKAGE" --disable-automatic-resolution -c release --arch arm64 --arch x86_64)
swift build "${BUILD_ARGS[@]}" --product archivesuite
BIN_DIR="$(swift build "${BUILD_ARGS[@]}" --show-bin-path)"
BIN="$WORK/bundle/server/archivesuite"
install -m 755 "$BIN_DIR/archivesuite" "$BIN"
for architecture in arm64 x86_64; do
  /usr/bin/lipo "$BIN" -verify_arch "$architecture"
done

SIGN_ARGS=(--force --sign "$IDENTITY" --identifier com.archivesuite.cli --options runtime)
case "$IDENTITY" in
  "Developer ID Application"*) SIGN_ARGS+=(--timestamp) ;;
  *) SIGN_ARGS+=(--timestamp=none) ;;
esac
/usr/bin/codesign "${SIGN_ARGS[@]}" "$BIN"
/usr/bin/codesign --verify --all-architectures --strict "$BIN"

NOTICES="$WORK/bundle/Notices"
install -d -m 755 "$NOTICES"
install -m 644 "$ROOT/LICENSE" "$NOTICES/ArchiveSuite.txt"
# Include the license and attribution files from the exact SwiftPM checkouts used in the build.
CHECKOUTS="$PACKAGE/.build/checkouts"
for dependency in eventsource swift-atomics swift-collections swift-log swift-nio swift-sdk swift-system; do
  install -d -m 755 "$NOTICES/$dependency"
  for license in "$CHECKOUTS/$dependency"/LICENSE*; do
    install -m 644 "$license" "$NOTICES/$dependency/"
  done
  for attribution in "$CHECKOUTS/$dependency"/NOTICE*; do
    [ ! -f "$attribution" ] || install -m 644 "$attribution" "$NOTICES/$dependency/"
  done
done
install -m 644 "$CHECKOUTS/swift-nio/Sources/CNIOLLHTTP/LICENSE" "$NOTICES/swift-nio/LLHTTP.txt"

BUNDLE="$WORK/ArchiveSuite.mcpb"
"$MCPB" pack "$WORK/bundle" "$BUNDLE"
cp "$BUNDLE" "$WORK/unsigned.zip"
CHAIN=()
if [ -n "${MCPB_SIGN_INTERMEDIATE:-}" ]; then
  CHAIN=(--intermediate "$MCPB_SIGN_INTERMEDIATE")
fi
"$MCPB" sign "$BUNDLE" --cert "$CERT" --key "$KEY" ${CHAIN[@]+"${CHAIN[@]}"}
# MCPB 2.1.2 delegates verification to an unimplemented Node Forge method.
# Check the detached signature against the precise packed bytes and the configured certificate.
python3 - "$BUNDLE" "$WORK/unsigned.zip" "$WORK/signature.der" <<'PY'
from pathlib import Path
import sys

bundle, unsigned, signature = map(Path, sys.argv[1:])
payload = unsigned.read_bytes()
data = bundle.read_bytes()
header, footer = b"MCPB_SIG_V1", b"MCPB_SIG_END"
prefix = payload + header
if not data.startswith(prefix) or not data.endswith(footer):
    sys.exit("MCPB signing changed the packed bytes or omitted the signature.")
trailer = data[len(prefix):-len(footer)]
der = trailer[4:]
if not der or int.from_bytes(trailer[:4], "little") != len(der):
    sys.exit("Invalid MCPB signature length.")
signature.write_bytes(der)
PY
if [ -n "${MCPB_SIGN_INTERMEDIATE:-}" ] || [ -n "${MCPB_SIGN_CA_BUNDLE:-}" ]; then
  VERIFY_CERTS="$WORK/verify-certs.pem"
  cat "$CERT" ${MCPB_SIGN_INTERMEDIATE:+"$MCPB_SIGN_INTERMEDIATE"} > "$VERIFY_CERTS"
  # These are code-signing identities. Check the configured signer and trust
  # chain without applying LibreSSL's default S/MIME email-signing purpose.
  /usr/bin/openssl smime -verify -binary -inform DER -in "$WORK/signature.der" \
    -content "$WORK/unsigned.zip" -purpose any -nointern \
    -CAfile "${MCPB_SIGN_CA_BUNDLE:-/etc/ssl/cert.pem}" \
    -certfile "$VERIFY_CERTS" -out /dev/null
else
  /usr/bin/openssl smime -verify -binary -inform DER -in "$WORK/signature.der" \
    -content "$WORK/unsigned.zip" -noverify -nointern -certfile "$CERT" -out /dev/null
fi

install -d -m 755 "$DEST" "$DEST/archive-suite"
install -m 755 "$BIN" "$DEST/archivesuite"
install -m 644 "$BUNDLE" "$DEST/ArchiveSuite.mcpb"
install -m 644 "$PACKAGE/skills/archive-suite/SKILL.md" "$DEST/archive-suite/SKILL.md"
/usr/bin/ditto "$NOTICES" "$DEST/Notices"
