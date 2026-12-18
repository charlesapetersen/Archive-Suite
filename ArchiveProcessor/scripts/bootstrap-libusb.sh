#!/usr/bin/env bash
# Build from a verified upstream release, with no package-manager dependency.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
DEST="$HERE/../macOS/Vendor/libusb"
VERSION=1.0.30
SHA=fea36f34f9156400209595e300840767ab1a385ede1dc7ee893015aea9c6dbaf
TARBALL="libusb-$VERSION.tar.bz2"
SOURCE="${ARCHIVE_LIBUSB_SOURCE:-$DEST/$TARBALL}"
SDK="$(xcrun --sdk macosx --show-sdk-path)"
SDK_VER="$(xcrun --sdk macosx --show-sdk-build-version 2>/dev/null || printf '%s' "$SDK")"
CLANG_VER="$(xcrun clang --version | head -n 1)"
SCRIPT_SHA="$(shasum -a 256 "$0" | awk '{print $1}')"
# Cache outputs within the worktree, keyed by the verified source and the selected SDK/toolchain.
KEY="$(printf '%s\n' "$SHA" "$SDK_VER" "$CLANG_VER" "$SCRIPT_SHA" | shasum -a 256 | awk '{print $1}')"
# The machine-wide cache (W52.ops-cold-worktree-caches) holds the verified tarball and one built copy per KEY, so a
# cold worktree copies the library instead of downloading and compiling both slices (as bootstrap-pdfium.sh and
# bootstrap-qpdf.sh do). A copy taken from it is marked `cached:<KEY>` and is never accepted by a Release build,
# which compiles its own from the verified source. Best-effort: an absent, damaged or unwritable cache falls back
# to the download and build below.
VENDOR_CACHE="${ARCHIVE_VENDOR_CACHE:-$HOME/Library/Caches/ArchiveSuiteRehearsal/vendor}"
CACHED_BUILD="$VENDOR_CACHE/libusb-$VERSION-$KEY"
verify() {
    [ "$(shasum -a 256 "$1" | awk '{print $1}')" = "$SHA" ]
}
built_ok() {
    [ -f "$1/lib/libusb.a" ] && [ -f "$1/include/libusb.h" ] && [ -f "$1/COPYING" ] &&
        [ -f "$1/artifacts.sha256" ] && (cd "$1" && shasum -a 256 -c artifacts.sha256 >/dev/null 2>&1)
}
clone() { cp -c "$1" "$2" 2>/dev/null || cp "$1" "$2"; }
# rename(2), not mv: mv onto an existing directory moves the source INSIDE it and succeeds (archivecore-cache.sh).
rename_dir() { python3 -c 'import os, sys; os.rename(sys.argv[1], sys.argv[2])' "$1" "$2" 2>/dev/null; }
DEST_KEY="$(cat "$DEST/build-key" 2>/dev/null || true)"
if built_ok "$DEST" && { [ "$DEST_KEY" = "$KEY" ] || [ ! -w "$DEST" ] ||
    { [ "$DEST_KEY" = "cached:$KEY" ] && [ "${CONFIGURATION:-}" != "Release" ]; }; }; then
    exit 0
fi
mkdir -p "$DEST/lib" "$DEST/include"
# Stage and verify everything first; $DEST changes only once the staged copy checks out. The verified tarball goes
# beside the library too: release/build-suite-dmg.sh ships it from there.
cache_hit() {
    local stage
    stage="$(mktemp -d "$DEST/.stage.XXXXXXXX")" || return 1
    if ! { { if [ -f "$SOURCE" ]; then verify "$SOURCE"
             else clone "$VENDOR_CACHE/$TARBALL" "$stage/$TARBALL" && verify "$stage/$TARBALL"; fi; } &&
           mkdir "$stage/lib" "$stage/include" &&
           clone "$CACHED_BUILD/lib/libusb.a" "$stage/lib/libusb.a" &&
           clone "$CACHED_BUILD/include/libusb.h" "$stage/include/libusb.h" &&
           clone "$CACHED_BUILD/COPYING" "$stage/COPYING" &&
           clone "$CACHED_BUILD/artifacts.sha256" "$stage/artifacts.sha256" &&
           built_ok "$stage"; } 2>/dev/null; then
        rm -rf "$stage"
        return 1
    fi
    rm -f "$DEST/build-key"
    { [ ! -f "$stage/$TARBALL" ] || mv "$stage/$TARBALL" "$SOURCE"; } &&
        mv "$stage/lib/libusb.a" "$DEST/lib/libusb.a" &&
        mv "$stage/include/libusb.h" "$DEST/include/libusb.h" &&
        mv "$stage/COPYING" "$DEST/COPYING" &&
        mv "$stage/artifacts.sha256" "$DEST/artifacts.sha256" &&
        built_ok "$DEST" && printf 'cached:%s\n' "$KEY" > "$DEST/build-key"
    local rc=$?
    rm -rf "$stage"
    return $rc
}
if [ "${CONFIGURATION:-}" != "Release" ] && [ -z "${ARCHIVE_LIBUSB_SOURCE:-}" ] && built_ok "$CACHED_BUILD" &&
    [ "$(cat "$CACHED_BUILD/build-key" 2>/dev/null || true)" = "$KEY" ] && cache_hit; then
    exit 0
fi
WORK="$(mktemp -d /private/tmp/archive-libusb.XXXXXXXX)"
STAGE="$(mktemp -d "$DEST/.stage.XXXXXXXX")"
trap 'rm -rf "$WORK" "$STAGE"' EXIT
if [ ! -f "$SOURCE" ] && [ -z "${ARCHIVE_LIBUSB_SOURCE:-}" ] && [ -f "$VENDOR_CACHE/$TARBALL" ] &&
    cp "$VENDOR_CACHE/$TARBALL" "$STAGE/$TARBALL" 2>/dev/null && verify "$STAGE/$TARBALL"; then
    mv "$STAGE/$TARBALL" "$SOURCE"
fi
if [ ! -f "$SOURCE" ] && [ -z "${ARCHIVE_LIBUSB_SOURCE:-}" ]; then
    curl --fail --location --retry 2 --silent --show-error \
        "https://github.com/libusb/libusb/releases/download/v$VERSION/$TARBALL" -o "$WORK/$TARBALL"
    verify "$WORK/$TARBALL" || { echo "libusb source digest mismatch" >&2; exit 1; }
    cp "$WORK/$TARBALL" "$STAGE/$TARBALL"
    mv "$STAGE/$TARBALL" "$SOURCE"
fi
verify "$SOURCE" || { echo "libusb source digest mismatch" >&2; exit 1; }
if [ "$SOURCE" != "$DEST/$TARBALL" ] && ! cmp -s "$SOURCE" "$DEST/$TARBALL"; then
    cp "$SOURCE" "$STAGE/$TARBALL"
    mv "$STAGE/$TARBALL" "$DEST/$TARBALL"
fi
if [ ! -f "$DEST/lib/libusb.a" ] || [ ! -f "$DEST/include/libusb.h" ] || [ ! -f "$DEST/COPYING" ] ||
    [ "$(cat "$DEST/build-key" 2>/dev/null || true)" != "$KEY" ] ||
    ! (cd "$DEST" && shasum -a 256 -c artifacts.sha256 >/dev/null 2>&1); then
    tar -xf "$SOURCE" -C "$WORK"
    for arch in arm64 x86_64; do
        mkdir "$WORK/$arch"
        (
            cd "$WORK/$arch"
            CC="$(xcrun --find clang)" CFLAGS="-arch $arch -isysroot $SDK -mmacosx-version-min=14.0 -O2" \
                LDFLAGS="-arch $arch -isysroot $SDK -mmacosx-version-min=14.0" \
                "../libusb-$VERSION/configure" --host="$arch-apple-darwin" --enable-static --disable-shared
            make -j2
        ) >"$WORK/$arch.log" 2>&1 || { tail -80 "$WORK/$arch.log" >&2; exit 1; }
    done
    xcrun lipo -create "$WORK/arm64/libusb/.libs/libusb-1.0.a" "$WORK/x86_64/libusb/.libs/libusb-1.0.a" \
        -output "$WORK/libusb.a"
    xcrun lipo "$WORK/libusb.a" -verify_arch arm64
    xcrun lipo "$WORK/libusb.a" -verify_arch x86_64
    cp "$WORK/libusb.a" "$WORK/libusb-$VERSION/libusb/libusb.h" "$WORK/libusb-$VERSION/COPYING" "$STAGE"
    mv "$STAGE/libusb.a" "$DEST/lib/libusb.a"
    mv "$STAGE/libusb.h" "$DEST/include/libusb.h"
    mv "$STAGE/COPYING" "$DEST/COPYING"
    (cd "$DEST" && shasum -a 256 lib/libusb.a include/libusb.h COPYING) > "$DEST/artifacts.sha256"
    printf '%s\n' "$KEY" > "$DEST/build-key"
fi
# Seed the machine-wide cache (tarball, then this KEY's own build) atomically; never fail the build over it.
if mkdir -p "$VENDOR_CACHE" 2>/dev/null; then
    if [ ! -f "$VENDOR_CACHE/$TARBALL" ] && cp "$SOURCE" "$VENDOR_CACHE/.$TARBALL.$$" 2>/dev/null &&
        verify "$VENDOR_CACHE/.$TARBALL.$$"; then
        mv -n "$VENDOR_CACHE/.$TARBALL.$$" "$VENDOR_CACHE/$TARBALL" 2>/dev/null || true
    fi
    rm -f "$VENDOR_CACHE/.$TARBALL.$$"
    if [ ! -d "$CACHED_BUILD" ] && [ "$(cat "$DEST/build-key" 2>/dev/null || true)" = "$KEY" ] && built_ok "$DEST"; then
        seed="$VENDOR_CACHE/.libusb-$KEY.$$"
        if mkdir -p "$seed/lib" "$seed/include" 2>/dev/null &&
            cp "$DEST/lib/libusb.a" "$seed/lib/" && cp "$DEST/include/libusb.h" "$seed/include/" &&
            cp "$DEST/COPYING" "$DEST/artifacts.sha256" "$DEST/build-key" "$seed/" && built_ok "$seed"; then
            rename_dir "$seed" "$CACHED_BUILD" || true
        fi
        rm -rf "$seed"
    fi
fi
