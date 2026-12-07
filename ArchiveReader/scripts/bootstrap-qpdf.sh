#!/bin/bash
# Build the Reader's in-process PDF copier once per architecture. The guest build
# uses the copy staged by its host. Nothing is fetched or executed by the app.
set -euo pipefail

qpdf=12.4.3
jpeg=3.1.3
arch="$(uname -m)"
key="qpdf-$qpdf-jpeg-$jpeg-macos14-$arch"
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
vendor="$here/../macOS/Vendor"
cache="$HOME/Library/Caches/ArchiveSuiteRehearsal/vendor"
dest="$vendor/$key"

ready() {
    [ -f "$1/READY" ] && [ -f "$1/libqpdf.a" ] && [ -f "$1/libjpeg.a" ] &&
        [ -f "$1/include/qpdf/QPDF.hh" ] && [ -f "$1/NOTICE" ]
}

install_copy() (
    local source="$1" install
    mkdir -p "$vendor"
    install="$(mktemp -d "$vendor/.qpdf.XXXXXX")"
    trap 'rm -rf "$install"' EXIT
    cp -R "$source" "$install/$key"
    mv -n "$install/$key" "$vendor/" || ready "$dest"
    ready "$dest"
)

ready "$dest" && exit 0
if ready "$cache/$key"; then
    install_copy "$cache/$key"
    exit 0
fi
if [ "${1:-}" != "--build" ]; then
    echo "Run ArchiveReader/scripts/bootstrap-qpdf.sh --build on the build host to stage the pinned PDF copy library." >&2
    exit 1
fi
. "$here/../../ops/autonomous/heavy-enter.sh"

export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
command -v cmake >/dev/null || { echo "The first Reader build requires CMake (brew install cmake)." >&2; exit 1; }

mkdir -p "$cache"
work="$(mktemp -d "$cache/.qpdf.XXXXXX")"
trap 'rm -rf "$work"' EXIT
fetch() {
    local url="$1" sha="$2" filename
    filename="${url##*/}"
    if [ -f "$cache/$filename" ]; then
        cp "$cache/$filename" "$work/$filename"
    else
        curl --fail --silent --show-error --location --proto '=https' --retry 2 -o "$work/$filename" "$url"
    fi
    (cd "$work" && printf '%s  %s\n' "$sha" "$filename" | shasum -a 256 -c -)
    if [ ! -f "$cache/$filename" ]; then
        cp "$work/$filename" "$work/download"
        mv -n "$work/download" "$cache/$filename" || [ -f "$cache/$filename" ]
    fi
    tar -xzf "$work/$filename" -C "$work"
}

fetch "https://github.com/qpdf/qpdf/releases/download/v$qpdf/qpdf-$qpdf.tar.gz" \
    c65364f01a47bdbbe3347288fcb47974138192b780827ef815fc677429733563
fetch "https://github.com/libjpeg-turbo/libjpeg-turbo/releases/download/$jpeg/libjpeg-turbo-$jpeg.tar.gz" \
    075920b826834ac4ddf97661cc73491047855859affd671d52079c6867c1c6c0

common=(-DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_DEPLOYMENT_TARGET=14.0 "-DCMAKE_OSX_ARCHITECTURES=$arch")
cmake -S "$work/libjpeg-turbo-$jpeg" -B "$work/jpeg-build" "${common[@]}" \
    -DENABLE_SHARED=OFF -DWITH_SIMD=OFF -DWITH_TURBOJPEG=OFF
cmake --build "$work/jpeg-build" --target jpeg-static --parallel 4
mkdir "$work/jpeg-include"
cp "$work/libjpeg-turbo-$jpeg/src/jpeglib.h" "$work/libjpeg-turbo-$jpeg/src/jmorecfg.h" \
    "$work/jpeg-build/jconfig.h" "$work/jpeg-include/"
# Use CMake's explicit JPEG paths even on hosts that have a Homebrew JPEG installed.
cmake -S "$work/qpdf-$qpdf" -B "$work/qpdf-build" "${common[@]}" \
    -DBUILD_SHARED_LIBS=OFF -DBUILD_STATIC_LIBS=ON -DUSE_IMPLICIT_CRYPTO=OFF -DREQUIRE_CRYPTO_NATIVE=ON \
    -DPKG_CONFIG_EXECUTABLE=/usr/bin/false -DSTATIC_JPEG=ON \
    "-DLIBJPEG_H_PATH=$work/jpeg-include" "-DLIBJPEG_LIB_PATH=$work/jpeg-build/libjpeg.a"
cmake --build "$work/qpdf-build" --target libqpdf --parallel 4
staged="$work/$key"
mkdir -p "$staged/include"
cp -R "$work/qpdf-$qpdf/include/qpdf" "$staged/include/"
cp "$work/qpdf-build/libqpdf/libqpdf.a" "$work/jpeg-build/libjpeg.a" "$staged/"
cat "$work/qpdf-$qpdf/LICENSE.txt" "$work/qpdf-$qpdf/NOTICE.md" \
    "$work/libjpeg-turbo-$jpeg/LICENSE.md" "$work/libjpeg-turbo-$jpeg/README.ijg" > "$staged/NOTICE"
touch "$staged/READY"
mv -n "$staged" "$cache/" || ready "$cache/$key"
install_copy "$cache/$key"
