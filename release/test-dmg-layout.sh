#!/bin/bash
# Run build-suite-dmg.sh --no-build end to end on scratch apps with a stand-in disk-image tool, and check
# W50.beta-dmg-kit-off-dmg (owner, 2026-12-09): the packaged DMG holds only the three apps, the
# Applications shortcut and Agent Tools; the libusb relink kit is written and verified BESIDE it; and the
# packaged-DMG check refuses a DMG that still carries a libusb file. Nothing touches /tmp's real outputs.
# Usage: release/test-dmg-layout.sh   (exit 0 = all cases pass)
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
root="$scratch/Release worktree"
bin="$root/bin"
out="$scratch/out"
mkdir -p "$root/release" "$bin" "$out"
cp "$here/build-suite-dmg.sh" "$root/release/build-suite-dmg.sh"

cat > "$bin/git" <<'SH'
#!/bin/bash
[[ "$3 $4 $5" == 'rev-parse --short HEAD' ]] && printf '%s\n' c0ffee123
SH
cat > "$bin/codesign" <<'SH'
#!/bin/bash
case "$1" in
  --verify) exit 0 ;;
  -d) printf '%s\n' '<plist><dict/></plist>' ;;
  *) exit 2 ;;
esac
SH
cat > "$bin/osascript" <<'SH'
#!/bin/bash
exit 1  # Finder styling is skipped, as on a headless Mac.
SH
# A disk image is a tar of its folder: create packs -srcfolder, convert copies, attach -mountpoint unpacks.
# INJECT names an extra top-level file to slip into the image, to prove the packaged check refuses it.
cat > "$bin/hdiutil" <<'SH'
#!/bin/bash
cmd="$1"; shift
case "$cmd" in
  create)
    src=""; while [ "$#" -gt 1 ]; do [ "$1" = -srcfolder ] && src="$2"; shift; done
    [ -n "${INJECT:-}" ] && : > "$src/$INJECT"
    tar -cf "$1" -C "$src" . ;;
  attach)
    mnt=""; img=""; while [ "$#" -gt 0 ]; do
      case "$1" in -mountpoint) mnt="$2"; shift ;; -*) ;; *) img="$1" ;; esac; shift; done
    [ -n "$mnt" ] && tar -xf "$img" -C "$mnt"
    echo "/dev/disk99	Apple_HFS	${mnt:-/Volumes/stand-in}" ;;
  convert) cp "$1" "${@: -1}" ;;
  detach) exit 0 ;;
  imageinfo) exit 0 ;;
  *) exit 2 ;;
esac
SH
cat > "$root/release/build-agent-tools.sh" <<'SH'
#!/bin/bash
mkdir -p "$2/archive-suite" "$2/Notices" && : > "$2/archivesuite" && : > "$2/ArchiveSuite.mcpb"
SH
cat > "$root/release/retain-dsyms.sh" <<'SH'
#!/bin/bash
exit 0
SH
cat > "$root/release/audit-macos-app.py" <<'PY'
import sys
print(f"AUDITED {sys.argv[1]}")
PY
: > "$root/release/dmg-background.png"
chmod +x "$bin/"* "$root/release/"*.sh

export BUILD_NUMBER=7 SIGN_IDENTITY= TEAM_ID= NOTARY_PROFILE= DMG_OUT_DIR="$out"
export LIBUSB_RELINK_KIT="$scratch/input kit.zip"
printf 'release-matched kit bytes\n' > "$LIBUSB_RELINK_KIT"
for app in ArchiveProcessor ArchiveReader ArchiveNotes; do
  contents="$root/$app/macOS/build/rel/Build/Products/Release/$app.app/Contents"
  mkdir -p "$contents"
  /usr/bin/python3 - "$contents/Info.plist" <<'PY'
import plistlib, sys
with open(sys.argv[1], "wb") as f:
    plistlib.dump({"CFBundleShortVersionString": "3.0.0", "CFBundleVersion": "7", "ArchiveGitSHA": "c0ffee123"}, f)
PY
done
notice="$root/ArchiveProcessor/macOS/build/rel/Build/Products/Release/ArchiveProcessor.app/Contents/Resources/ThirdParty/libusb"
mkdir -p "$notice"
printf 'signed libusb notice\n' > "$notice/NOTICE.txt"

failures=0
fail() { echo "FAIL $1" >&2; cat "$scratch/run.log" >&2; failures=$((failures + 1)); }

# 1. The release layout: five visible entries, the kit beside the DMG with the input's exact bytes.
status=0
PATH="$bin:$PATH" bash "$root/release/build-suite-dmg.sh" 3.0.0 --no-build >"$scratch/run.log" 2>&1 || status=$?
dmg="$out/ArchiveSuite-3.0.0.dmg"
if [ "$status" != 0 ] || [ ! -f "$dmg" ]; then
  fail "release layout: packager exit $status"
else
  listing="$(tar -tf "$dmg" | sed -n 's#^\./\([^/][^/]*\)/\{0,1\}$#\1#p' | LC_ALL=C sort -u | tr '\n' '|')"
  want='.background|Agent Tools|Applications|ArchiveNotes.app|ArchiveProcessor.app|ArchiveReader.app|'
  if [ "$listing" != "$want" ]; then fail "release layout: DMG holds $listing"
  elif ! cmp -s "$LIBUSB_RELINK_KIT" "$out/libusb Relink Kit.zip"; then fail "release layout: kit beside the DMG differs"
  elif ! grep -qF "libusb relink kit (release asset" "$scratch/run.log"; then fail "release layout: kit location not reported"
  else echo "PASS release layout: three apps, Applications, Agent Tools; kit beside the DMG"; fi
fi

# 2. A DMG that still carries a libusb file is refused, and no kit is written for it.
mv "$out/libusb Relink Kit.zip" "$scratch/previous kit.zip" 2>/dev/null || true
for extra in "libusb Notice.txt" "libusb Relink Kit.zip"; do
  status=0
  INJECT="$extra" PATH="$bin:$PATH" bash "$root/release/build-suite-dmg.sh" 3.0.0 --no-build >"$scratch/run.log" 2>&1 || status=$?
  if [ "$status" = 0 ] || ! grep -qF "packaged DMG entries differ" "$scratch/run.log"; then fail "refuses $extra: exit $status"
  elif [ -e "$out/libusb Relink Kit.zip" ]; then fail "refuses $extra: kit written beside a refused DMG"
  else echo "PASS refuses a DMG carrying $extra"; fi
done

# 3. Packaging still requires the kit.
status=0
LIBUSB_RELINK_KIT= PATH="$bin:$PATH" bash "$root/release/build-suite-dmg.sh" 3.0.0 --no-build >"$scratch/run.log" 2>&1 || status=$?
if [ "$status" = 2 ] && grep -qF "requires LIBUSB_RELINK_KIT" "$scratch/run.log"; then echo "PASS packaging requires the kit"
else fail "packaging without the kit: exit $status"; fi

[ "$failures" = 0 ]
