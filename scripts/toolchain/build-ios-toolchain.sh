#!/bin/bash
# Build clang + lld + libLLVM for iOS arm64 from LLVM source and package them as
# the three Dylix runtime frameworks (clang / lld / libLLVM .xcframework).
#
# The app dlopen()s clang.framework/clang and lld.framework/lld, which import
# LLVM symbols from libLLVM.framework/libLLVM at runtime. LLVM's own shared
# library target hard-codes GNU ld flags unless CMAKE_SYSTEM_NAME is "Darwin",
# so the LLVM dylib is linked here from the static archives instead.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT"

LLVM_VERSION="${LLVM_VERSION:-18.1.8}"
DEPLOYMENT_TARGET="${IPHONEOS_DEPLOYMENT_TARGET:-15.0}"
BUILD="${BUILD_DIR:-$ROOT/build/toolchain}"
SRC="$BUILD/llvm-project-$LLVM_VERSION.src"
NATIVE="$BUILD/native"
IOS="$BUILD/ios"
OUT="$BUILD/out"
JOBS="${JOBS:-$(sysctl -n hw.ncpu)}"

SYSROOT="$(xcrun --sdk iphoneos --show-sdk-path)"
echo "LLVM $LLVM_VERSION | iOS SDK $SYSROOT | jobs $JOBS"

mkdir -p "$BUILD"

if [ ! -d "$SRC/llvm" ]; then
    archive="$BUILD/llvm-project-$LLVM_VERSION.src.tar.xz"
    if [ ! -f "$archive" ]; then
        echo "== downloading LLVM $LLVM_VERSION =="
        curl -fL --retry 3 -o "$archive.part" \
            "https://github.com/llvm/llvm-project/releases/download/llvmorg-$LLVM_VERSION/llvm-project-$LLVM_VERSION.src.tar.xz"
        mv "$archive.part" "$archive"
    fi
    echo "== extracting =="
    tar -xf "$archive" -C "$BUILD"
fi

# ---------------------------------------------------------------- native tools
# Cross-compiling to iOS needs host tablegen binaries.
if [ ! -x "$NATIVE/bin/llvm-tblgen" ] || [ ! -x "$NATIVE/bin/clang-tblgen" ]; then
    echo "== configure native tablegen =="
    cmake -G Ninja -S "$SRC/llvm" -B "$NATIVE" \
        -DCMAKE_BUILD_TYPE=Release \
        -DLLVM_TARGETS_TO_BUILD=AArch64 \
        -DLLVM_ENABLE_PROJECTS=clang \
        -DLLVM_INCLUDE_TESTS=OFF -DLLVM_INCLUDE_EXAMPLES=OFF \
        -DLLVM_INCLUDE_BENCHMARKS=OFF -DLLVM_INCLUDE_DOCS=OFF \
        -DLLVM_ENABLE_TERMINFO=OFF -DLLVM_ENABLE_ZLIB=OFF -DLLVM_ENABLE_ZSTD=OFF \
        -DLLVM_ENABLE_LIBXML2=OFF -DLLVM_ENABLE_LIBEDIT=OFF \
        -DLLVM_ENABLE_BINDINGS=OFF -DLLVM_ENABLE_LIBPFM=OFF
    echo "== build native tablegen =="
    ninja -C "$NATIVE" -j "$JOBS" llvm-tblgen clang-tblgen
fi

# ------------------------------------------------------------------ iOS build
echo "== configure iOS build =="
cmake -G Ninja -S "$SRC/llvm" -B "$IOS" \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_SYSTEM_NAME=iOS \
    -DCMAKE_OSX_SYSROOT=iphoneos \
    -DCMAKE_OSX_ARCHITECTURES=arm64 \
    -DCMAKE_OSX_DEPLOYMENT_TARGET="$DEPLOYMENT_TARGET" \
    -DCMAKE_MACOSX_BUNDLE=OFF \
    -DCMAKE_C_FLAGS="-D__STDC_CONSTANT_MACROS -D__STDC_FORMAT_MACROS -D__STDC_LIMIT_MACROS" \
    -DCMAKE_CXX_FLAGS="-D__STDC_CONSTANT_MACROS -D__STDC_FORMAT_MACROS -D__STDC_LIMIT_MACROS" \
    -DLLVM_TARGETS_TO_BUILD=AArch64 \
    -DLLVM_ENABLE_PROJECTS="clang;lld" \
    -DLLVM_BUILD_LLVM_DYLIB=OFF \
    -DLLVM_LINK_LLVM_DYLIB=OFF \
    -DLLVM_NATIVE_TOOL_DIR="$NATIVE/bin" \
    -DLLVM_TABLEGEN="$NATIVE/bin/llvm-tblgen" \
    -DCLANG_TABLEGEN="$NATIVE/bin/clang-tblgen" \
    -DLLVM_ENABLE_TERMINFO=OFF -DLLVM_ENABLE_ZLIB=OFF -DLLVM_ENABLE_ZSTD=OFF \
    -DLLVM_ENABLE_LIBXML2=OFF -DLLVM_ENABLE_LIBEDIT=OFF -DLLVM_ENABLE_LIBPFM=OFF \
    -DLLVM_ENABLE_BINDINGS=OFF -DLLVM_ENABLE_BACKTRACES=OFF \
    -DLLVM_ENABLE_ASSERTIONS=OFF -DLLVM_ENABLE_MODULES=OFF \
    -DLLVM_INCLUDE_TESTS=OFF -DLLVM_INCLUDE_EXAMPLES=OFF \
    -DLLVM_INCLUDE_BENCHMARKS=OFF -DLLVM_INCLUDE_DOCS=OFF -DLLVM_INCLUDE_UTILS=OFF \
    -DCLANG_ENABLE_STATIC_ANALYZER=OFF -DCLANG_ENABLE_ARCMT=OFF \
    -DCLANG_ENABLE_CLANGD=OFF -DCLANG_ENABLE_HLSL=OFF \
    -DLLVM_BUILD_UTILS=OFF -DLLVM_BUILD_TOOLS=ON

echo "== build clang + lld =="
ninja -C "$IOS" -j "$JOBS" clang lld

# ---------------------------------------------------------------- packaging
echo "== packaging frameworks =="
rm -rf "$OUT"
mkdir -p "$OUT"

for name in libLLVM clang lld; do
    mkdir -p "$OUT/$name.xcframework/ios-arm64/$name.framework"
done

LLVM_FRAMEWORK="$OUT/libLLVM.xcframework/ios-arm64/libLLVM.framework"
CLANG_FRAMEWORK="$OUT/clang.xcframework/ios-arm64/clang.framework"
LLD_FRAMEWORK="$OUT/lld.xcframework/ios-arm64/lld.framework"
IOS_SYSTEM="$ROOT/Vendor/ios_system.xcframework/ios-arm64"
TARGET_FLAGS=(-target "arm64-apple-ios$DEPLOYMENT_TARGET" -isysroot "$SYSROOT")

# Use every LLVM static archive that was actually produced. Extracting the
# subset from the clang link line silently dropped objects that clang itself
# does not reference directly (llvm::opt::OptTable, llvm::coverage, ...), which
# then surfaced as undefined symbols when linking clang.framework.
LLVM_ARCHIVES=$(ls "$IOS"/lib/libLLVM*.a)
echo "LLVM archives: $(echo "$LLVM_ARCHIVES" | wc -l | tr -d ' ')"

echo "== diagnose llvm::outs in the Support archive =="
xcrun nm "$IOS/lib/libLLVMSupport.a" 2>/dev/null | grep '_ZN4llvm4outsEv' | head -n 3 || echo '  (outs not found in libLLVMSupport.a)'

echo "== link libLLVM.framework/libLLVM =="
# -all_load is unreliable on the current Apple linker; force_load every archive.
FORCE_LOAD=()
for archive in $LLVM_ARCHIVES; do
    FORCE_LOAD+=("-Wl,-force_load,$archive")
done
xcrun clang++ "${TARGET_FLAGS[@]}" -dynamiclib -o "$LLVM_FRAMEWORK/libLLVM" \
    "${FORCE_LOAD[@]}" \
    -F "$IOS_SYSTEM" -framework ios_system \
    -Wl,-install_name,@rpath/libLLVM.framework/libLLVM

echo "== libLLVM symbol report =="
echo "exported global symbols: $(xcrun nm -gU "$LLVM_FRAMEWORK/libLLVM" | wc -l | tr -d ' ')"
echo "-- outs() with visibility attributes:"
xcrun nm -m "$LLVM_FRAMEWORK/libLLVM" 2>/dev/null | grep '_ZN4llvm4outsEv' | head -n 3 || true
echo "-- outs() plain:"
xcrun nm "$LLVM_FRAMEWORK/libLLVM" 2>/dev/null | grep '_ZN4llvm4outsEv' | head -n 3 || true

# The clang/lld links below use -undefined error, which is the real check:
# if libLLVM genuinely lacks a symbol those links fail. nm -gU only lists
# export-trie entries, so it is not a reliable presence test here.
for sym in '_ZN4llvm4outsEv' '_ZN4llvm4errsEv' '_ZN4llvm2cl25ResetAllOptionOccurrencesEv' \
           '_ZN4llvm26remove_fatal_error_handlerEv'; do
    if ! xcrun nm "$LLVM_FRAMEWORK/libLLVM" | grep -q "$sym"; then
        echo "MISSING SYMBOL in libLLVM: $sym"
        exit 1
    fi
done
echo "libLLVM symbols present"

echo "== link clang.framework/clang =="
xcrun clang++ "${TARGET_FLAGS[@]}" -dynamiclib -o "$CLANG_FRAMEWORK/clang" \
    "$IOS"/tools/clang/tools/driver/CMakeFiles/clang.dir/*.o \
    -Wl,-all_load "$IOS"/lib/libclang*.a \
    "$LLVM_FRAMEWORK/libLLVM" \
    -Wl,-undefined,error \
    -F "$IOS_SYSTEM" -framework ios_system \
    -Wl,-install_name,@rpath/clang.framework/clang

echo "== link lld.framework/lld =="
xcrun clang++ "${TARGET_FLAGS[@]}" -dynamiclib -o "$LLD_FRAMEWORK/lld" \
    -I "$SRC/llvm/include" -I "$IOS/include" \
    "$ROOT/Toolchain/lld_macho_link_compat.cpp" \
    "$IOS"/tools/lld/tools/lld/CMakeFiles/lld.dir/*.o \
    -Wl,-all_load "$IOS"/lib/liblld*.a \
    "$LLVM_FRAMEWORK/libLLVM" \
    -Wl,-undefined,error \
    -F "$IOS_SYSTEM" -framework ios_system \
    -Wl,-install_name,@rpath/lld.framework/lld

# Headers/modulemap/Info.plist come from the pinned frameworks, only the
# binaries and the available-library list change.
for name in libLLVM clang lld; do
    src="$ROOT/Vendor/$name.xcframework"
    dst="$OUT/$name.xcframework"
    cp "$src/ios-arm64/$name.framework/Info.plist" "$dst/ios-arm64/$name.framework/Info.plist"
    for extra in Headers Modules; do
        if [ -d "$src/ios-arm64/$name.framework/$extra" ]; then
            cp -R "$src/ios-arm64/$name.framework/$extra" "$dst/ios-arm64/$name.framework/"
        fi
    done
    cp "$src/Info.plist" "$dst/Info.plist"
    # The rebuilt frameworks only carry the device slice.
    /usr/libexec/PlistBuddy -c "Delete :AvailableLibraries:1" "$dst/Info.plist"
done

echo "== stripping =="
for binary in "$LLVM_FRAMEWORK/libLLVM" "$CLANG_FRAMEWORK/clang" "$LLD_FRAMEWORK/lld"; do
    xcrun strip -x "$binary"
done

echo "== exported entry points =="
for binary in "$LLVM_FRAMEWORK/libLLVM" "$CLANG_FRAMEWORK/clang" "$LLD_FRAMEWORK/lld"; do
    echo "-- $binary ($(stat -f%z "$binary") bytes)"
    xcrun nm -gU "$binary" 2>/dev/null | grep -E '_main$|cc1_main|macho4link|ResetAllOptionOccurrences|remove_fatal_error_handler|llvm4outsEv|llvm4errsEv' || true
done

echo "== result =="
du -sh "$OUT"/*.xcframework
