#!/bin/bash
# Builds stupid-app and stupid-app-macros as fully static musl executables, for Alpine Linux and
# other hosts without glibc, and packages dist/stupid-app-linux-<arch>-musl.tar.gz.
#
#   bash scripts/build-linux-musl.sh
#
# Runs on glibc Linux of the same architecture as the output, with the Swift 6.4.2 toolchain on
# PATH; swift.org has no Alpine toolchain, so this doesn't run on Alpine itself. The kernel headers
# come from the build host (linux-libc-dev). Installs Swift's Static Linux SDK when it is missing.
#
# DeviceKit needs OpenSSL 3, for a PSK cipher BoringSSL doesn't have, and the SDK's libssl and
# libcrypto are BoringSSL, which the SDK's libcurl (URLSession) needs. Both end up in one executable
# and export the same names, so OpenSSL is built here with every symbol prefixed `stupid_`, and its
# headers map the usual names onto the prefixed ones.
set -euo pipefail

swift_version=6.4.2
sdk_version=0.1.0
sdk_sha256=3786b179936d9cc9e266dd506bd1654176358d7b25288e243359f4d17cc4dc5a
openssl_version=3.5.10
openssl_sha256=809c73022dfbda5dc7c6c6908cb838d59cbbace61c02f4e6b5cbf0b3c456ca03

root=$(cd "$(dirname "$0")/.." && pwd)
arch=$(uname -m)
case "${arch}" in
  aarch64|x86_64) ;;
  *) echo "unsupported architecture ${arch}" >&2; exit 2 ;;
esac
triple="${arch}-swift-linux-musl"
work="${root}/.build/musl-deps/${arch}"
jobs=${STUPID_APP_BUILD_JOBS:-$(nproc)}
mkdir -p "${work}"

swift --version 2>/dev/null | grep -q "Swift version ${swift_version} " || {
  echo "Swift ${swift_version} is required on PATH: the Static Linux SDK only works with the toolchain of its own version" >&2
  exit 1
}

# Swift's Static Linux SDK.
sdk="swift-${swift_version}-RELEASE_static-linux-${sdk_version}"
if ! swift sdk list | grep -qx "${sdk}"; then
  swift sdk install \
    "https://download.swift.org/swift-${swift_version}-release/static-sdk/swift-${swift_version}-RELEASE/${sdk}.artifactbundle.tar.gz" \
    --checksum "${sdk_sha256}"
fi
sysroot=$(swift sdk configure --show-configuration "${sdk}" "${triple}" | sed -n 's/^sdkRootPath: //p')
[ -d "${sysroot}/usr/include" ] || { echo "no sysroot for ${triple} in ${sdk}" >&2; exit 1; }

# The kernel's userspace headers (linux/if_tun.h, linux/rtnetlink.h), which the SDK leaves out. Only
# these directories: the rest of /usr/include is glibc's.
kernel="${work}/kernel-headers"
rm -rf "${kernel}" && mkdir -p "${kernel}"
cp -r /usr/include/linux /usr/include/asm-generic "${kernel}/"
cp -r "/usr/include/${arch}-linux-gnu/asm" "${kernel}/asm"

# OpenSSL, with prefixed symbols.
openssl="${work}/openssl-${openssl_version}"
if [ ! -f "${openssl}/lib/pkgconfig/openssl.pc" ]; then
  tools=$(dirname "$(readlink -f "$(command -v swift)")")
  build=$(mktemp -d)
  trap 'rm -rf "${build}"' EXIT
  curl -fsSL --retry 3 -o "${build}/openssl.tar.gz" \
    "https://github.com/openssl/openssl/releases/download/openssl-${openssl_version}/openssl-${openssl_version}.tar.gz"
  echo "${openssl_sha256}  ${build}/openssl.tar.gz" | sha256sum -c --quiet
  tar -xzf "${build}/openssl.tar.gz" -C "${build}" --no-same-owner
  (
    cd "${build}/openssl-${openssl_version}"
    CC="${tools}/clang --target=${triple} --sysroot=${sysroot} -idirafter ${kernel}" \
    AR="${tools}/llvm-ar" RANLIB="${tools}/llvm-ranlib" \
      ./Configure "linux-${arch}" no-shared no-module no-dso no-apps no-tests no-docs \
        --prefix=/usr --libdir=lib --openssldir=/etc/ssl
    make -s -j"${jobs}" build_libs
  )
  rm -rf "${openssl}" && mkdir -p "${openssl}/lib/pkgconfig" "${openssl}/include"
  source="${build}/openssl-${openssl_version}"
  cp -r "${source}/include/openssl" "${openssl}/include/"
  "${tools}/llvm-nm" --defined-only --extern-only --format=just-symbols \
    "${source}/libssl.a" "${source}/libcrypto.a" 2>/dev/null \
    | grep -E '^[A-Za-z_][A-Za-z0-9_]*$' | LC_ALL=C sort -u > "${build}/symbols"
  sed 's/.*/& stupid_&/' "${build}/symbols" > "${build}/redefine"
  for library in ssl crypto; do
    "${tools}/llvm-objcopy" --redefine-syms="${build}/redefine" \
      "${source}/lib${library}.a" "${openssl}/lib/libstupid_${library}.a"
  done
  # Not the names OpenSSL's headers define as macros themselves (EVP_aes_256_cfb and its like).
  sed -nE 's/^ *# *define +([A-Za-z_][A-Za-z0-9_]*).*/\1/p' "${openssl}"/include/openssl/*.h \
    | LC_ALL=C sort -u > "${build}/macros"
  {
    echo "#pragma once"
    LC_ALL=C comm -23 "${build}/symbols" "${build}/macros" | sed 's/.*/#define & stupid_&/'
  } > "${openssl}/include/openssl/stupid_prefix.h"
  # Every public header reaches one of these before it declares anything.
  for header in configuration.h macros.h opensslconf.h; do
    sed -i '1i #include <openssl/stupid_prefix.h>' "${openssl}/include/openssl/${header}"
  done
  cat > "${openssl}/lib/pkgconfig/openssl.pc" <<PC
Name: OpenSSL
Description: OpenSSL with stupid_-prefixed symbols, for the static musl build
Version: ${openssl_version}
Cflags: -I${openssl}/include
Libs: -L${openssl}/lib -lstupid_ssl -lstupid_crypto
PC
fi

export PKG_CONFIG_PATH="${openssl}/lib/pkgconfig"
build=(swift build -c release --swift-sdk "${triple}" -j "${jobs}")
main=("${build[@]}" --package-path "${root}" --product stupid-app -Xcc -idirafter -Xcc "${kernel}")
macros=("${build[@]}" --package-path "${root}/Tools/StupidAppMacros" --product stupid-app-macros)

# Yams 5 doesn't compile with the musl SDK, where both `_float` and `_Builtin_float` declare
# DBL_DECIMAL_DIG. This is the fix from Yams 6 (jpsim/Yams), applied to SwiftPM's checkout; drop it
# when Package.swift moves to Yams 6.
swift package --package-path "${root}" resolve
representer="${root}/.build/checkouts/Yams/Sources/Yams/Representer.swift"
if ! grep -q '^import var _float.DBL_DECIMAL_DIG' "${representer}"; then
  chmod u+w "${representer}"
  sed -i 's/^import Foundation$/&\n#if canImport(Musl)\nimport var _float.DBL_DECIMAL_DIG\n#endif/' "${representer}"
  grep -q '^import var _float.DBL_DECIMAL_DIG' "${representer}"
fi

"${main[@]}"
"${macros[@]}"

stage=$(mktemp -d)
cp "$("${main[@]}" --show-bin-path)/stupid-app" "$("${macros[@]}" --show-bin-path)/stupid-app-macros" "${stage}/"
"$(dirname "$(readlink -f "$(command -v swift)")")/llvm-objcopy" --strip-debug "${stage}/stupid-app"
"$(dirname "$(readlink -f "$(command -v swift)")")/llvm-objcopy" --strip-debug "${stage}/stupid-app-macros"
cp "${root}/THIRD_PARTY_NOTICES.md" "${stage}/"
cp "${root}/Tools/StupidAppMacros/Sources/VendoredFoundationMacros/LICENSE.md" "${stage}/swift-foundation-LICENSE.md"
for binary in stupid-app stupid-app-macros; do
  if readelf -lW "${stage}/${binary}" | grep -q INTERP; then
    echo "${binary} is dynamically linked" >&2; exit 1
  fi
done
mkdir -p "${root}/dist"
package="${root}/dist/stupid-app-linux-${arch}-musl.tar.gz"
tar -czf "${package}" -C "${stage}" stupid-app stupid-app-macros THIRD_PARTY_NOTICES.md swift-foundation-LICENSE.md
rm -rf "${stage}"
tar -tzvf "${package}"
sha256sum "${package}"
