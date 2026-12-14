#!/bin/bash
# Exercise the DMG entry point with scratch apps and stop at the staging boundary.
# An optional script path lets this regression run against the original packager.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
export S128_SCRATCH="$scratch"
root="$scratch/Release worktree"
bin="$root/bin"
mkdir -p "$root/release" "$bin" "$scratch/tmp"
cp "${1:-$here/build-suite-dmg.sh}" "$root/release/build-suite-dmg.sh"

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
cat > "$bin/hdiutil" <<'SH'
#!/bin/bash
echo 'UNEXPECTED: disk image tool invoked' >&2
exit 2
SH
cat > "$bin/mktemp" <<'SH'
#!/bin/bash
echo 'STAGE directory requested' >&2
exec /usr/bin/mktemp -d "$S128_SCRATCH/tmp/stage.XXXXXXXX"
SH
cat > "$bin/rm" <<'SH'
#!/bin/bash
# Allow the packager to clean its scratch stage, and protect its shared DMG output paths.
if [[ "$#" == 2 && "$1" == -rf && "$2" == "$S128_SCRATCH/tmp/"* ]]; then
  exec /bin/rm "$@"
fi
echo 'UNEXPECTED: removal outside the scratch stage' >&2
exit 2
SH
cat > "$root/release/build-agent-tools.sh" <<'SH'
#!/bin/bash
[[ "${2##*/}" == 'Agent Tools' && -d "${2%/*}" ]] || exit 2
echo "STAGING reached for $1"
exit 97  # Controlled stop before any DMG output is touched.
SH
# The scratch apps have no dSYMs; dSYM retention has its own regression (test-retain-dsyms.sh).
cat > "$root/release/retain-dsyms.sh" <<'SH'
#!/bin/bash
exit 0
SH
chmod +x "$bin/"* "$root/release/build-agent-tools.sh" "$root/release/retain-dsyms.sh"

# Stand in for the Mach-O/linkage audit. Match the kit to the Processor on disk,
# including the executable digest, just as the real kit audit does.
cat > "$root/release/audit-macos-app.py" <<'PY'
import hashlib
import json
import plistlib
from pathlib import Path
import sys
from zipfile import ZipFile

app = Path(sys.argv[1])
if app.stem == "ArchiveProcessor":
    kit = sys.argv[sys.argv.index("--libusb-relink-kit") + 1]
    info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
    executable = app / "Contents/MacOS/ArchiveProcessor"
    with ZipFile(kit) as bundle:
        receipt = json.loads(bundle.read("relink-check.json"))
    expected = {
        "version": info["CFBundleShortVersionString"],
        "git_sha": info["ArchiveGitSHA"],
        "processor_sha256": hashlib.sha256(executable.read_bytes()).hexdigest(),
    }
    if receipt != expected:
        sys.exit("kit receipt disagrees with Processor on disk")
    print("libusb kit matches Processor on disk")
print(f"AUDITED {app.stem}")
PY

export BUILD_NUMBER=202 SIGN_IDENTITY= TEAM_ID= NOTARY_PROFILE=
export LIBUSB_RELINK_KIT="$scratch/libusb Relink Kit.zip"
requested_version=2.0.0
failures=0

run_case() {
  local label="$1" stale_app="$2" stale_field="$3" expected_app="$4" status=0 log="$scratch/run.log"
  python3 - "$root" "$requested_version" "$stale_app" "$stale_field" <<'PY'
import hashlib
import json
import os
import plistlib
from pathlib import Path
import sys
from zipfile import ZipFile

root, requested_version, stale_app, stale_field = sys.argv[1:]
for app in ("ArchiveProcessor", "ArchiveReader", "ArchiveNotes"):
    identity = [requested_version, os.environ["BUILD_NUMBER"], "c0ffee123"]
    if stale_app in ("all", app):
        for index, field in enumerate(("version", "build", "sha")):
            if stale_field in ("all", field):
                identity[index] = ["1.0.0", "101", "decafe456"][index]
    contents = Path(root) / app / f"macOS/build/rel/Build/Products/Release/{app}.app/Contents"
    contents.mkdir(parents=True, exist_ok=True)
    with (contents / "Info.plist").open("wb") as plist:
        plistlib.dump(dict(zip(("CFBundleShortVersionString", "CFBundleVersion", "ArchiveGitSHA"), identity)), plist)
    if app == "ArchiveProcessor":
        executable = contents / "MacOS/ArchiveProcessor"
        executable.parent.mkdir(exist_ok=True)
        executable.write_text("Synthetic Processor executable\n" + " ".join(identity))
        notice = contents / "Resources/ThirdParty/libusb/NOTICE.txt"
        notice.parent.mkdir(parents=True, exist_ok=True)
        notice.write_text("Synthetic libusb notice\n")
        receipt = {"version": identity[0], "git_sha": identity[2],
                   "processor_sha256": hashlib.sha256(executable.read_bytes()).hexdigest()}
        with ZipFile(os.environ["LIBUSB_RELINK_KIT"], "w") as bundle:
            bundle.writestr("relink-check.json", json.dumps(receipt))
PY
  PATH="$bin:$PATH" bash "$root/release/build-suite-dmg.sh" "$requested_version" --no-build >"$log" 2>&1 || status=$?
  if [[ "$status" != 1 ]] || grep -qF 'UNEXPECTED:' "$log"; then
    echo "FAIL $label: unexpected packager result (exit $status)" >&2
    cat "$log" >&2
    exit 1
  fi
  if [[ -n "$expected_app" ]]; then
    if grep -qF 'STAGE directory requested' "$log" || ! grep -qF "$expected_app.app version mismatch" "$log"; then
      echo "FAIL $label: expected $expected_app to be refused before staging" >&2
      cat "$log" >&2
      failures=$((failures + 1))
      return
    fi
    grep -F "$expected_app.app version mismatch" "$log"
  else
    for marker in 'libusb kit matches Processor on disk' 'AUDITED ArchiveProcessor' \
                  'AUDITED ArchiveReader' 'AUDITED ArchiveNotes' "STAGING reached for $requested_version"; do
      if ! grep -F "$marker" "$log"; then
        echo "FAIL $label: missing $marker" >&2
        cat "$log" >&2
        exit 1
      fi
    done
  fi
  echo "PASS $label"
}

run_case 'matching prebuilt set' none none ''
run_case 'old prebuilt set with its matching kit' all all ArchiveProcessor
run_case 'Processor version only' ArchiveProcessor version ArchiveProcessor
run_case 'Reader build only' ArchiveReader build ArchiveReader
run_case 'Notes SHA only' ArchiveNotes sha ArchiveNotes
[[ "$failures" == 0 ]]
