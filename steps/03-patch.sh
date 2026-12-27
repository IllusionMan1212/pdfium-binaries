#!/bin/bash -eux

PATCHES="$PWD/patches"
SOURCE="${PDFium_SOURCE_DIR:-pdfium}"
OS="${PDFium_TARGET_OS:?}"
TARGET_CPU="${PDFium_TARGET_CPU:?}"
TARGET_ENVIRONMENT="${PDFium_TARGET_ENVIRONMENT:-}"
ENABLE_V8=${PDFium_ENABLE_V8:-false}
BUILD_TYPE=${PDFium_BUILD_TYPE:-shared}
EXTERNAL_FREETYPE_HARFBUZZ=${PDFium_EXTERNAL_FREETYPE_HARFBUZZ:-false}

apply_patch() {
  local FILE="$1"
  local DIR="${2:-.}"
  patch --verbose -p1 -d "$DIR" -i "$FILE"
}

pushd "${SOURCE}"
# GNU ld can't read CREL relocations; strip the flag so the static lib links anywhere.
# (-i.bak, with the suffix attached, is the one spelling GNU and macOS sed both take.)
sed -i.bak 's/"-Wa,--crel,--allow-experimental-crel"//' build/config/compiler/BUILD.gn

case "$BUILD_TYPE" in
  shared)
    [ "$OS" != "emscripten" ] && apply_patch "$PATCHES/shared_library.patch"
    ;;
  static)
    apply_patch "$PATCHES/static_library.patch"
    # std::to_array over 65536 elements exceeds clang's constexpr step limit
    # with the system libstdc++; use a plain C array instead.
    sed -i.bak \
      -e 's/constexpr auto kTextLayoutCodeProperties = std::to_array<uint16_t>({/constexpr uint16_t kTextLayoutCodeProperties[] = {/' \
      -e '/fx_ucddata\.inc/{n;s/^});$/};/;}' \
      -e 's/kTextLayoutCodeProperties\.size()/std::size(kTextLayoutCodeProperties)/g' \
      core/fxcrt/fx_unicode.cpp
    ;;
esac

apply_patch "$PATCHES/public_headers.patch"
apply_patch "$PATCHES/clang_rt.patch" build

[ "$EXTERNAL_FREETYPE_HARFBUZZ" == "true" ] && apply_patch "$PATCHES/external_freetype_harfbuzz.patch"

[ "$ENABLE_V8" == "true" ] && apply_patch "$PATCHES/v8/pdfium.patch"

case "$OS" in
  android)
    apply_patch "$PATCHES/android/build.patch" build
    ;;

  ios)
    apply_patch "$PATCHES/ios/pdfium.patch"
    [ "$ENABLE_V8" == "true" ] && apply_patch "$PATCHES/ios/v8.patch" v8
    ;;

  mac)
    apply_patch "$PATCHES/mac/build.patch" build
    ;;

  linux)
    [ "$ENABLE_V8" == "true" ] && apply_patch "$PATCHES/linux/v8.patch" v8
    ;;

  emscripten)
    apply_patch "$PATCHES/wasm/pdfium.patch"
    apply_patch "$PATCHES/wasm/build.patch" build
    if [ "$ENABLE_V8" == "true" ]; then
      apply_patch "$PATCHES/wasm/v8.patch" v8
    fi
    mkdir -p "build/config/wasm"
    cp "$PATCHES/wasm/config.gn" "build/config/wasm/BUILD.gn"
    ;;

  win)
    apply_patch "$PATCHES/win/build.patch" build

    VERSION=${PDFium_VERSION:-0.0.0.0}
    YEAR=$(date +%Y)
    VERSION_CSV=${VERSION//./,}
    export YEAR VERSION VERSION_CSV
    envsubst < "$PATCHES/win/resources.rc" > "resources.rc"
    ;;
esac

case "$TARGET_ENVIRONMENT" in
  musl)
    apply_patch "$PATCHES/musl/pdfium.patch"
    apply_patch "$PATCHES/musl/build.patch" build
    mkdir -p "build/toolchain/linux/musl"
    cp "$PATCHES/musl/toolchain.gn" "build/toolchain/linux/musl/BUILD.gn"
    ;;
esac

case "$TARGET_CPU" in
  mipsel|mips64el)
    apply_patch "$PATCHES/mips64el/build.patch" build
    apply_patch "$PATCHES/mips64el/highway.patch" third_party/highway/src
    ;;
  ppc64)
    apply_patch "$PATCHES/ppc64/pdfium.patch"
    apply_patch "$PATCHES/ppc64/build.patch" build
    ;;
esac

popd
