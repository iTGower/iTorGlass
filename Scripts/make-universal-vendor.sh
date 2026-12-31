#!/usr/bin/env bash
set -euo pipefail
ROOT="/Users/itgemini/Documents/Completed projects/Shatl"
cd "$ROOT"

if ! command -v cmake >/dev/null 2>&1 || ! command -v ninja >/dev/null 2>&1; then
  if [[ ! -x ".build/python-tools/cmake/data/bin/cmake" ]]; then
    echo "📦 Установка локальных cmake и ninja..."
    python3 -m pip install --target .build/python-tools cmake ninja
  fi
  export PATH="$ROOT/.build/python-tools/cmake/data/bin:$ROOT/.build/python-tools/bin:$PATH"
fi

BACKUP="$ROOT/.build/arm64-backup"
mkdir -p "$BACKUP"
cp -f "Vendor/Artifacts/openssl/macos-arm64/lib/libssl.a" "$BACKUP/libssl-arm64.a"
cp -f "Vendor/Artifacts/openssl/macos-arm64/lib/libcrypto.a" "$BACKUP/libcrypto-arm64.a"
cp -f "Vendor/Artifacts/libtorrent/macos-arm64/lib/libtorrent-rasterbar.a" "$BACKUP/libtorrent-arm64.a"

echo "🔨 [1/2] Сборка OpenSSL 3.6.5 под x86_64..."
SRC_OSSL="$ROOT/.build/vendor-src-x86/openssl-3.6.5"
rm -rf "$SRC_OSSL" && mkdir -p "$ROOT/.build/vendor-src-x86" "Vendor/Sources"
if [[ ! -f "Vendor/Sources/openssl-3.6.5.tar.gz" ]]; then
  curl -fL "https://github.com" -o "Vendor/Sources/openssl-3.6.5.tar.gz"
fi
tar -xzf "Vendor/Sources/openssl-3.6.5.tar.gz" -C "$ROOT/.build/vendor-src-x86"
(
  cd "$SRC_OSSL"
  SDKROOT="$(xcrun --sdk macosx --show-sdk-path)"
  export CFLAGS="-arch x86_64 -mmacosx-version-min=15.0 -isysroot $SDKROOT"
  export LDFLAGS="-arch x86_64 -mmacosx-version-min=15.0 -isysroot $SDKROOT"
  perl ./Configure darwin64-x86_64-cc no-shared no-tests no-module no-apps --prefix=/usr/local --libdir=lib
  make -j "$(sysctl -n hw.ncpu)"
  make install_sw DESTDIR="$SRC_OSSL/.stage"
)

lipo -create "$BACKUP/libssl-arm64.a" "$SRC_OSSL/.stage/usr/local/lib/libssl.a" -output "Vendor/Artifacts/openssl/macos-arm64/lib/libssl.a"
lipo -create "$BACKUP/libcrypto-arm64.a" "$SRC_OSSL/.stage/usr/local/lib/libcrypto.a" -output "Vendor/Artifacts/openssl/macos-arm64/lib/libcrypto.a"
lipo -info Vendor/Artifacts/openssl/macos-arm64/lib/*.a

echo "🔨 [2/2] Сборка libtorrent 2.0.14 под x86_64..."
SRC_LT="$ROOT/.build/vendor-src-x86/libtorrent-rasterbar-2.0.14"
BLD_LT="$ROOT/.build/vendor-build-x86/libtorrent"
INST_LT="$ROOT/.build/vendor-inst-x86/libtorrent"
rm -rf "$SRC_LT" "$BLD_LT" "$INST_LT"
if [[ ! -f "Vendor/Sources/libtorrent-rasterbar-2.0.14.tar.gz" ]]; then
  curl -fL "https://github.com" -o "Vendor/Sources/libtorrent-rasterbar-2.0.14.tar.gz"
fi
tar -xzf "Vendor/Sources/libtorrent-rasterbar-2.0.14.tar.gz" -C "$ROOT/.build/vendor-src-x86"
patch -d "$SRC_LT" -p1 < "Vendor/Patches/libtorrent-metadata-progress.patch"

cmake -S "$SRC_LT" -B "$BLD_LT" -G Ninja   -DCMAKE_BUILD_TYPE=Release   -DCMAKE_OSX_ARCHITECTURES=x86_64   -DCMAKE_OSX_DEPLOYMENT_TARGET=15.0   -DCMAKE_INSTALL_PREFIX="$INST_LT"   -DBUILD_SHARED_LIBS=OFF -Dpython-bindings=OFF -Dpython-egg-info=OFF -Dbuild_tests=OFF -Dbuild_examples=OFF -Dbuild_tools=OFF   -DOPENSSL_ROOT_DIR="$ROOT/Vendor/Artifacts/openssl/macos-arm64" -DOPENSSL_USE_STATIC_LIBS=TRUE   -DBOOST_INCLUDEDIR="$ROOT/Vendor/Artifacts/boost/include" -DBoost_INCLUDE_DIR="$ROOT/Vendor/Artifacts/boost/include" -DBoost_NO_SYSTEM_PATHS=TRUE

cmake --build "$BLD_LT" --target install -j "$(sysctl -n hw.ncpu)"

lipo -create "$BACKUP/libtorrent-arm64.a" "$INST_LT/lib/libtorrent-rasterbar.a" -output "Vendor/Artifacts/libtorrent/macos-arm64/lib/libtorrent-rasterbar.a"
lipo -info Vendor/Artifacts/libtorrent/macos-arm64/lib/libtorrent-rasterbar.a
echo "🎉 Все библиотеки теперь Universal (arm64 + x86_64)!"
