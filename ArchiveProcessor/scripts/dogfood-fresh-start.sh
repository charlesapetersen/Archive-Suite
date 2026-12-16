#!/bin/bash
# Make Archive Processor open as a first run before an owner dogfood round (TESTING.md, "Owner dogfood rounds").
# Moves the previous round's state into a dated backup folder in ~/Downloads with a MOVED manifest; it deletes only
# the regenerable web caches. Without --apply it prints the plan and changes nothing.
#
#   dogfood-fresh-start.sh [--apply] [--keep-models] [--clear-keys] [--app PATH]
#
#   --keep-models  leave the downloaded local models in place (default: move them, so the wizard offers the download)
#   --clear-keys   also delete the API keys the app stored in the login Keychain. This cannot be undone: the keys
#                  have to be pasted in again by hand. Default: keep them.
#   --app PATH     the test copy to register as the default Archive Processor (for archiveprocessor:// links).
#                  Default: the newest ~/Downloads/ArchiveLab-*-proc-dogfood/ArchiveProcessor.app.
#
# Debug builds share the bundle ID com.archivelabapp.processor, so a Debug build launched on this Mac after the reset
# writes settings back. Run this last, just before the owner opens the app.
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/require-unsandboxed.sh"
set -euo pipefail

bundle="com.archivelabapp.processor"
apply=0 keep_models=0 clear_keys=0 app=""
while [ $# -gt 0 ]; do
  case "$1" in
    --apply) apply=1 ;;
    --keep-models) keep_models=1 ;;
    --clear-keys) clear_keys=1 ;;
    --app) app="${2:?--app needs a path}"; shift ;;
    -h|--help) sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "unknown option: $1" >&2; exit 2 ;;
  esac
  shift
done

lib="$HOME/Library"
support="$lib/Application Support/ArchiveProcessor"
support_bundle="$lib/Application Support/$bundle"
if [ -z "$app" ]; then
  app="$(ls -dt "$HOME"/Downloads/ArchiveLab-*-proc-dogfood/ArchiveProcessor.app 2>/dev/null | head -1 || true)"
fi
output_dir="$(defaults read "$bundle" outputDirectory 2>/dev/null || true)"
stamp="$(date +%Y-%m-%d-%H%M)"
backup="$HOME/Downloads/ArchiveProcessor-state-$stamp"

# Each entry: path<TAB>description. Only paths that exist are listed.
moves=()
add() { [ -e "$1" ] && moves+=("$1	$2") || true; }
add "$support/pending_run.json" "interrupted run"
add "$support/pending_catalogue.json" "catalogue queue"
add "$support/settings-general.json" "general settings"
add "$support/paid-requests.sqlite" "paid-requests ledger"
[ "$keep_models" = 1 ] || add "$support/Local Models" "downloaded local models"
for f in "$support"/catalogue-work-* "$support"/*.lock; do add "$f" "run scratch or lock"; done
add "$support_bundle" "Improve OCR request records"
[ -n "$output_dir" ] && add "$output_dir/.archivesuite" "collection settings and run records in the output folder"
[ "$output_dir" = "$HOME/Downloads" ] || add "$HOME/Downloads/.archivesuite" "collection settings for ~/Downloads"
caches=("$lib/Caches/$bundle" "$lib/HTTPStorages/$bundle" "$lib/Saved Application State/$bundle.savedState")
has_prefs=0; defaults export "$bundle" - >/dev/null 2>&1 && has_prefs=1

echo "Archive Processor fresh start$([ "$apply" = 1 ] || echo ' (plan only; add --apply to do it)')"
echo "Backup folder: $backup"
[ "$has_prefs" = 1 ] && echo "  move    preferences ($bundle), exported as a plist"
for m in ${moves[@]+"${moves[@]}"}; do echo "  move    ${m%%	*}  (${m#*	})"; done
for c in "${caches[@]}"; do [ -e "$c" ] && echo "  delete  $c  (regenerable cache)"; done
if [ "$clear_keys" = 1 ]; then echo "  delete  API keys in the login Keychain (service $bundle) - cannot be undone"
else echo "  keep    API keys in the login Keychain (service $bundle)"; fi
[ "$keep_models" = 1 ] && echo "  keep    downloaded local models"
if [ -n "$app" ] && [ -d "$app" ]; then echo "  register $app"; else echo "  register: no test copy found (pass --app)"; fi

[ "$apply" = 1 ] || exit 0

if pgrep -f "ArchiveProcessor.app/Contents/MacOS/ArchiveProcessor" >/dev/null; then
  echo "Archive Processor is running. Quit every copy first." >&2
  exit 1
fi

mkdir -p "$backup"
manifest="$backup/MOVED-$stamp.md"
{
  echo "# Archive Processor state moved aside on $stamp"
  echo
  echo "Moved by ArchiveProcessor/scripts/dogfood-fresh-start.sh so the next launch is a first run."
  echo "Restore preferences with \`defaults import $bundle <plist>\` while the app is closed; move folders back to restore them."
  echo
  echo "| Original path | Saved as | What it is |"
  echo "|---|---|---|"
} > "$manifest"
if [ "$has_prefs" = 1 ]; then
  defaults export "$bundle" "$backup/$bundle.plist"
  defaults delete "$bundle"
  echo "| ~/Library/Preferences/$bundle.plist | $bundle.plist | preferences |" >> "$manifest"
fi
i=0
for m in ${moves[@]+"${moves[@]}"}; do
  src="${m%%	*}" what="${m#*	}"
  i=$((i + 1))
  rel="${src#"$HOME"/}"
  dest="$backup/$(printf '%02d' "$i")-$(basename "$src" | sed 's/^\./dot-/')"
  mv "$src" "$dest"
  echo "| ~/$rel | $(basename "$dest") | $what |" >> "$manifest"
done
for c in "${caches[@]}"; do rm -rf "$c"; done
echo >> "$manifest"
if [ "$clear_keys" = 1 ]; then
  n=0
  while security delete-generic-password -s "$bundle" >/dev/null 2>&1; do n=$((n + 1)); done
  echo "Deleted $n API key(s) from the login Keychain." >> "$manifest"
  echo "Deleted $n API key(s) from the login Keychain."
else
  echo "API keys were kept in the login Keychain (service $bundle)." >> "$manifest"
fi
if [ -n "$app" ] && [ -d "$app" ]; then
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$app"
fi
echo "Done. Backup and manifest: $backup"
