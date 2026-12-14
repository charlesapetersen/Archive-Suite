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
if [ -f "$DEST/lib/libusb.a" ] && [ -f "$DEST/include/libusb.h" ] && [ -f "$DEST/COPYING" ] &&
    [ -f "$DEST/artifacts.sha256" ] &&
    (cd "$DEST" && shasum -a 256 -c artifacts.sha256 >/dev/null 2>&1) &&
    { [ "$(cat "$DEST/build-key" 2>/dev/null || true)" = "$KEY" ] || [ ! -w "$DEST" ]; }; then
    exit 0
fi
mkdir -p "$DEST/lib" "$DEST/include"
WORK="$(mktemp -d /private/tmp/archive-libusb.XXXXXXXX)"
STAGE="$(mktemp -d "$DEST/.stage.XXXXXXXX")"
trap 'rm -rf "$WORK" "$STAGE"' EXIT
verify() {
    [ "$(shasum -a 256 "$1" | awk '{print $1}')" = "$SHA" ]
}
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
