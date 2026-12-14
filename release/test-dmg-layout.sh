#!/bin/bash
# Run build-suite-dmg.sh --no-build end to end on scratch apps with a stand-in disk-image tool, and check
# W50.beta2-dmg-no-agent-tools: the three apps and Applications shortcut are the only visible
# entries. Agent Tools and the matching libusb relink kit are ZIPs beside the DMG.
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
  -dvv) printf '%s\n' 'Identifier=com.archivelab.cli' 'flags=0x10000(runtime)' >&2 ;;
  *) exit 2 ;;
esac
SH
cat > "$bin/lipo" <<'SH'
#!/bin/bash
[[ "$#" == 3 && -x "$1" && "$2" == -verify_arch && ( "$3" == arm64 || "$3" == x86_64 ) ]]
SH
for build_tool in xcodegen xcodebuild; do
  printf '#!/bin/bash\nexit 0\n' > "$bin/$build_tool"
done
cat > "$bin/osascript" <<'SH'
#!/bin/bash
cat > "$DMG_OUT_DIR/finder-layout.txt"
exit 1  # Finder styling is skipped, as on a headless Mac.
SH
# A disk image is a tar of its folder: create packs -srcfolder, convert copies, attach -mountpoint unpacks.
# INJECT names an extra top-level entry to prove the packaged check refuses it.
cat > "$bin/hdiutil" <<'SH'
#!/bin/bash
cmd="$1"; shift
case "$cmd" in
  create)
    src=""; while [ "$#" -gt 1 ]; do [ "$1" = -srcfolder ] && src="$2"; shift; done
    case "${INJECT:-}" in
      "") ;;
      "Agent Tools") mkdir "$src/$INJECT" ;;
      *) : > "$src/$INJECT" ;;
    esac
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
set -e
[ "${REFUSE_AGENT_TOOLS:-0}" = 0 ]
mkdir -p "$2/archive-lab" "$2/Notices/dependency"
printf '#!/bin/bash\n' > "$2/archivelab"
chmod +x "$2/archivelab"
printf 'signed extension\n' > "$2/ArchiveLab.mcpb"
printf 'Archive Lab skill\n' > "$2/archive-lab/SKILL.md"
printf 'Archive Lab license\n' > "$2/Notices/ArchiveLab.txt"
printf 'dependency license\n' > "$2/Notices/dependency/LICENSE"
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

# 1. Four visible entries and two sibling ZIPs with their original payloads.
status=0
PATH="$bin:$PATH" bash "$root/release/build-suite-dmg.sh" 3.0.0 --no-build >"$scratch/run.log" 2>&1 || status=$?
dmg="$out/ArchiveLab-3.0.0.dmg"
tools_zip="$out/ArchiveLab-Agent-Tools-3.0.0.zip"
if [ "$status" != 0 ] || [ ! -f "$dmg" ]; then
  fail "release layout: packager exit $status"
else
  listing="$(tar -tf "$dmg" | sed -n 's#^\./\([^/][^/]*\)/\{0,1\}$#\1#p' | LC_ALL=C sort -u | tr '\n' '|')"
  want='.background|Applications|ArchiveNotes.app|ArchiveProcessor.app|ArchiveReader.app|'
  if [ "$listing" != "$want" ]; then fail "release layout: DMG holds $listing"
  elif grep -qF 'Agent Tools' "$out/finder-layout.txt"; then fail "release layout: Finder still positions Agent Tools"
  elif ! cmp -s "$LIBUSB_RELINK_KIT" "$out/libusb Relink Kit.zip"; then fail "release layout: kit beside the DMG differs"
  elif ! grep -qF "libusb relink kit (release asset" "$scratch/run.log"; then fail "release layout: kit location not reported"
  elif ! grep -qF "Optional Agent Tools (release asset" "$scratch/run.log"; then fail "release layout: Agent Tools location not reported"
  elif ! ditto -x -k "$tools_zip" "$scratch/extracted"; then fail "release layout: could not extract Agent Tools ZIP"
  else
    tools_dir="$scratch/extracted/Agent Tools"
    files="$(cd "$tools_dir" && find . -type f | LC_ALL=C sort | tr '\n' '|')"
    want='./ArchiveLab.mcpb|./Notices/ArchiveLab.txt|./Notices/dependency/LICENSE|./archive-lab/SKILL.md|./archivelab|'
    if [ "$files" != "$want" ] || [ ! -x "$tools_dir/archivelab" ]; then
      fail "release layout: Agent Tools ZIP has wrong files or executable permissions ($files)"
    else
      echo "PASS release layout: three apps and Applications; Agent Tools and relink kit beside the DMG"
    fi
  fi
fi

# 2. Refused DMGs must leave neither new nor stale sibling assets.
for extra in "Agent Tools" "libusb Notice.txt" "libusb Relink Kit.zip"; do
  touch "$tools_zip" "$out/libusb Relink Kit.zip"
  status=0
  INJECT="$extra" PATH="$bin:$PATH" bash "$root/release/build-suite-dmg.sh" 3.0.0 --no-build >"$scratch/run.log" 2>&1 || status=$?
  if [ "$status" = 0 ] || ! grep -qF "packaged DMG entries differ" "$scratch/run.log"; then fail "refuses $extra: exit $status"
  elif [ -e "$out/libusb Relink Kit.zip" ] || [ -e "$tools_zip" ]; then fail "refuses $extra: ZIPs beside a refused DMG"
  else echo "PASS refuses a DMG carrying $extra"; fi
done

# 3. Packaging still requires the kit.
status=0
LIBUSB_RELINK_KIT= PATH="$bin:$PATH" bash "$root/release/build-suite-dmg.sh" 3.0.0 --no-build >"$scratch/run.log" 2>&1 || status=$?
if [ "$status" = 2 ] && grep -qF "requires LIBUSB_RELINK_KIT" "$scratch/run.log"; then echo "PASS packaging requires the kit"
else fail "packaging without the kit: exit $status"; fi

# 4. The local test DMG's build mode audits apps without building or signing Agent Tools.
status=0
REFUSE_AGENT_TOOLS=1 LIBUSB_RELINK_KIT= PATH="$bin:$PATH" \
  bash "$root/release/build-suite-dmg.sh" 3.0.0 --audit-apps-only >"$scratch/run.log" 2>&1 || status=$?
if [ "$status" = 0 ] && grep -qF "Signed Release app and libusb notice audit passed" "$scratch/run.log"; then
  echo "PASS apps-only audit needs no Agent Tools"
else
  fail "apps-only audit: exit $status"
fi

[ "$failures" = 0 ]
