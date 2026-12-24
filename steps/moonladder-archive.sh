#!/bin/bash -eu

# Rebuilds the static library (after 06-build.sh) without PDFium's own FreeType and
# HarfBuzz. Moonladder's engine links both already, and two copies in one binary clash.
#
# The objects come from the library's own build rule, so this follows whatever PDFium's
# build puts in it.

set -o pipefail

OS=${PDFium_TARGET_OS:?}
SOURCE=${PDFium_SOURCE_DIR:-pdfium}
BUILD=${PDFium_BUILD_DIR:-$SOURCE/out}
EXCLUDE='^obj/third_party/(fx_freetype|harfbuzz)/'

LLVM="$(cd "$SOURCE" && pwd)/third_party/llvm-build/Release+Asserts/bin"

case "$OS" in
  win) LIBRARY="obj/pdfium.lib" ;;
  *)   LIBRARY="obj/libpdfium.a" ;;
esac

cd "$BUILD"

# "build obj/libpdfium.a: alink a.o b.o ... | implicit inputs || order-only inputs"
grep -E "^build $LIBRARY: alink " obj/pdfium.ninja \
  | tr -d '\r' \
  | sed -e 's/^build [^ ]*: alink //' -e 's/ |.*$//' \
  | tr ' ' '\n' \
  | grep -E '\.(o|obj)$' > all-objects.txt

grep -vE "$EXCLUDE" all-objects.txt > kept-objects.txt

for DIR in fx_freetype harfbuzz; do
  if ! grep -q "^obj/third_party/$DIR/" all-objects.txt; then
    echo "::error::No $DIR objects in $LIBRARY; has PDFium's build changed?"
    exit 1
  fi
done

rm -f "$LIBRARY"
case "$OS" in
  win) "$LLVM/lld-link.exe" -lib -nologo "-out:$LIBRARY" @kept-objects.txt ;;
  mac) libtool -static -no_warning_for_no_symbols -o "$LIBRARY" -filelist kept-objects.txt ;;
  *)   "$LLVM/llvm-ar" -r -c -s -D "$LIBRARY" @kept-objects.txt ;;
esac

echo "$LIBRARY: kept $(wc -l < kept-objects.txt) of $(wc -l < all-objects.txt) objects"

# Mach-O puts an underscore before C names.
NM="$LLVM/llvm-nm"
[ "$OS" == "win" ] && NM="$NM.exe"
[ -x "$NM" ] || NM=nm
"$NM" "$LIBRARY" > symbols.txt 2> /dev/null

if ! grep -qE ' T _?FPDF_InitLibrary\s*$' symbols.txt; then
  echo "::error::$LIBRARY does not define FPDF_InitLibrary"
  exit 1
fi
if grep -E ' T _?(FT_Init_FreeType|hb_shape)\s*$' symbols.txt; then
  echo "::error::$LIBRARY still contains FreeType or HarfBuzz"
  exit 1
fi
