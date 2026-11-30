#!/bin/bash
# Prepare native macOS 14 Release PDF helpers from pinned upstream sources.
# Run this explicitly before the Release build. Xcode performs no downloads.
set -euo pipefail

project="$(cd "$(dirname "$0")/../macOS" && pwd)"
vendor="$project/Vendor"
mkdir -p "$vendor"
work="$(mktemp -d "$vendor/.compression-build.XXXXXX")"
trap 'rm -rf "$work"' EXIT
cp "$0" "$work/recipe.sh"
product="$work/release-compression"
sdk="$(xcrun --sdk macosx --show-sdk-path)"
export MACOSX_DEPLOYMENT_TARGET=14.0
export CC="$(xcrun --sdk macosx --find clang)"
export CXX="$(xcrun --sdk macosx --find clang++)"
# CMake must use only the staged static libraries and the Apple SDK.
unset PKG_CONFIG_PATH CMAKE_PREFIX_PATH CMAKE_INCLUDE_PATH CMAKE_LIBRARY_PATH

fetch() {
  local name="$1" repository="$2" commit="$3"
  git init --quiet "$work/$name"
  git -C "$work/$name" fetch --quiet --depth 1 "https://github.com/$repository.git" "$commit"
  git -C "$work/$name" checkout --quiet --detach FETCH_HEAD
  [ "$(git -C "$work/$name" rev-parse HEAD)" = "$commit" ]
}
configure() {
  local name="$1"
  shift
  cmake -S "$work/$name" -B "$work/build/$architecture/$name" \
    -DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_ARCHITECTURES="$architecture" \
    -DCMAKE_OSX_DEPLOYMENT_TARGET=14.0 -DCMAKE_OSX_SYSROOT="$sdk" \
    -DCMAKE_INSTALL_PREFIX="$prefix" -DCMAKE_PREFIX_PATH="$prefix" \
    -DCMAKE_IGNORE_PREFIX_PATH="/opt/homebrew;/usr/local;/opt/local" \
    -DCMAKE_POLICY_VERSION_MINIMUM=3.10 "$@"
}
install_library() {
  local name="$1"
  cmake --build "$work/build/$architecture/$name" --parallel 4
  cmake --install "$work/build/$architecture/$name"
}
notice() { cp "$work/$1/$2" "$product/notices/$1-$2"; }

fetch libpng pnggroup/libpng cd952f49f95bb27154ae77dbb103032d95f6e580 # 1.6.59
fetch leptonica DanBloomberg/leptonica 13275a278eb55b5746e33f95fbf5a2c8f604b3ab # 1.87.0
fetch jbig2enc agl/jbig2enc 309b2d55c7dfdcf0ab6afccb6d88834afc0bf2c0 # 0.32
fetch libjpeg-turbo libjpeg-turbo/libjpeg-turbo c85e6b905bf237038faa936dab160ebfc5da0344 # 3.2.0
fetch qpdf qpdf/qpdf a898bb3a7289d1d05789d6d3f0d5dd534943a8da # 12.3.2

# Configure each architecture separately so CMake and codec feature detection
# use a single target, and link each slice only against its matching libraries.
for architecture in arm64 x86_64; do
  prefix="$work/install/$architecture"
  export PKG_CONFIG_LIBDIR="$prefix/lib/pkgconfig"
  zlib=(-DZLIB_INCLUDE_DIR="$sdk/usr/include" -DZLIB_LIBRARY="$sdk/usr/lib/libz.tbd")
  configure libpng "${zlib[@]}" -DPNG_SHARED=OFF -DPNG_FRAMEWORK=OFF -DPNG_TESTS=OFF -DPNG_TOOLS=OFF
  install_library libpng
  # The app gives jbig2 only PNG inputs. Avoid optional image-codec dependencies.
  configure leptonica "${zlib[@]}" -DBUILD_SHARED_LIBS=OFF -DBUILD_PROG=OFF \
    -DPNG_PNG_INCLUDE_DIR="$prefix/include" -DPNG_LIBRARY="$prefix/lib/libpng16.a" \
    -DENABLE_GIF=OFF -DENABLE_JPEG=OFF -DENABLE_TIFF=OFF -DENABLE_WEBP=OFF -DENABLE_OPENJPEG=OFF
  install_library leptonica
  configure jbig2enc -DBUILD_SHARED_LIBS=OFF -DLeptonica_DIR="$prefix/lib/cmake/leptonica"
  cmake --build "$work/build/$architecture/jbig2enc" --parallel 4 --target jbig2

  # The Intel assembly requires NASM. Use the portable codec on that slice
  # so both helpers can be built on the release Mac with the same prerequisites.
  simd=ON
  if [ "$architecture" = x86_64 ]; then simd=OFF; fi
  configure libjpeg-turbo -DWITH_SIMD="$simd" -DENABLE_SHARED=OFF -DENABLE_STATIC=ON -DWITH_TURBOJPEG=OFF -DWITH_TOOLS=OFF
  install_library libjpeg-turbo
  configure qpdf -DBUILD_SHARED_LIBS=OFF -DBUILD_STATIC_LIBS=ON -DBUILD_DOC=OFF \
    -DUSE_IMPLICIT_CRYPTO=OFF -DREQUIRE_CRYPTO_NATIVE=ON \
    -DLIBJPEG_H_PATH="$prefix/include" -DLIBJPEG_LIB_PATH="$prefix/lib/libjpeg.a" \
    -DZLIB_H_PATH="$sdk/usr/include" -DZLIB_LIB_PATH="$sdk/usr/lib/libz.tbd"
  cmake --build "$work/build/$architecture/qpdf" --parallel 4 --target qpdf
done

mkdir -p "$product/bin" "$product/notices"
lipo -create "$work/build/arm64/jbig2enc/jbig2" "$work/build/x86_64/jbig2enc/jbig2" -output "$product/bin/jbig2"
lipo -create "$work/build/arm64/qpdf/qpdf/qpdf" "$work/build/x86_64/qpdf/qpdf/qpdf" -output "$product/bin/qpdf"
notice libpng LICENSE
notice leptonica leptonica-license.txt
notice jbig2enc COPYING
cp "$work/jbig2enc/doc/PATENTS" "$product/notices/jbig2enc-PATENTS"
notice libjpeg-turbo LICENSE.md
notice libjpeg-turbo README.ijg
notice qpdf LICENSE.txt
notice qpdf NOTICE.md
# Save the bootstrap recipe with its output so Xcode can detect stale kegs.
cp "$work/recipe.sh" "$product/recipe.sh"

destination="$vendor/release-compression"
if [ -e "$destination" ]; then mv "$destination" "$work/previous"; fi
if ! mv "$product" "$destination"; then
  if [ -e "$work/previous" ]; then mv "$work/previous" "$destination"; fi
  exit 1
fi
echo "Prepared universal macOS 14 PDF helpers in $destination"
