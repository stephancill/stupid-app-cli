#!/bin/sh
# Installs Swift on Alpine Linux (aarch64), so stupid-app can build apps there. Run it as root:
#
#   sh alpine-setup.sh
#
# There is no Swift toolchain built for musl. swift.org's Ubuntu 24.04 one runs on Alpine once
# Ubuntu's own glibc and libraries are beside Alpine's (gcompat is not enough). They go in
# /usr/lib/aarch64-linux-gnu, /usr/lib/gcc and /usr/include, which Alpine leaves free, and nothing of
# Alpine's is replaced. Needs about 5 GB free while it installs; 4 GB stays in use.
#
# Everything downloaded is checked against swift.org's and Ubuntu's signing keys, pinned here by
# fingerprint. Safe to run again: finished parts are skipped.
set -eu

swift_version=6.4.2
swift_key=52BB7E3DE28A71BE22EC05FFEF80A866B47A981F
ubuntu_key=F6ECB3762474EDA9D21B7022871920D1991BC93C
ubuntu=https://ports.ubuntu.com/ubuntu-ports
triple=aarch64-linux-gnu
toolchain=/opt/swift-${swift_version}
marker=/usr/lib/${triple}/.stupid-app-glibc

# The libraries the toolchain and the programs it builds load, and what linking for glibc needs.
packages="libc6 libc6-dev linux-libc-dev libcrypt1 libcrypt-dev libgcc-s1 libgcc-13-dev libstdc++6
  libstdc++-13-dev zlib1g libxml2 libicu74 liblzma5 libcurl4t64 libnghttp2-14 libidn2-0
  libunistring5 librtmp1 libssh-4 libpsl5t64 libssl3t64 libgssapi-krb5-2 libkrb5-3 libk5crypto3
  libkrb5support0 libcom-err2 libkeyutils1 libldap2 libsasl2-2 libzstd1 libbrotli1 libgnutls30t64
  libp11-kit0 libtasn1-6 libhogweed6t64 libnettle8t64 libgmp10 libffi8 libsqlite3-0 libncurses6
  libtinfo6 libedit2 libbsd0 libmd0 libuuid1 libz3-4 libpython3.12t64 libexpat1"

fail() { echo "alpine-setup: $*" >&2; exit 1; }
[ -f /etc/alpine-release ] || fail "this is not Alpine Linux"
[ "$(uname -m)" = aarch64 ] || fail "only aarch64 is supported, this is $(uname -m)"
[ "$(id -u)" = 0 ] || fail "run it as root"
if [ ! -f "$marker" ] && [ -e /usr/include/stdio.h ]; then
  fail "/usr/include has musl's headers, which can't share it with glibc's. Remove musl-dev and what needs it (apk del build-base musl-dev), then run this again"
fi

# git for SwiftPM, the linkers for Swift, and what `stupid-app sdk import` and IPA packaging call.
apk add -q ca-certificates curl git binutils binutils-gold gnupg tar xz zip unzip zstd

work=$(mktemp -d /var/tmp/alpine-setup.XXXXXX)
trap 'gpgconf --homedir "$work/gnupg" --kill all 2>/dev/null || true; rm -rf "$work"' EXIT
trap 'exit 1' INT TERM
mkdir -m 700 "$work/gnupg"
fetch() { curl -fsSL --compressed --retry 3 -o "$2" "$1" || fail "could not download $1"; }
gpg() { command gpg --homedir "$work/gnupg" --batch --quiet "$@"; }
# verify <key fingerprint> <gpg --verify arguments>: a good signature by that key, or a subkey of it.
verify() {
  key=$1; shift
  gpg --status-fd 1 --verify "$@" 2>/dev/null | grep -Eq "^\[GNUPG:\] VALIDSIG .*$key\$"
}

if [ ! -f "$marker" ]; then
  echo "Installing Ubuntu 24.04's glibc and libraries"
  fetch "https://keyserver.ubuntu.com/pks/lookup?op=get&options=mr&search=0x$ubuntu_key" "$work/ubuntu.asc"
  gpg --import "$work/ubuntu.asc"
  : > "$work/index"
  # noble-updates after noble: the last entry for a package wins, which is the newer version.
  for suite in noble noble-updates; do
    fetch "$ubuntu/dists/$suite/InRelease" "$work/InRelease"
    verify "$ubuntu_key" "$work/InRelease" || fail "Ubuntu's signature on $suite is not valid"
    gpg --output "$work/Release" --yes --decrypt "$work/InRelease" 2>/dev/null
    for component in main universe; do
      path="$component/binary-arm64/Packages.xz"
      # The SHA256 section comes last; its hashes are the only 64-character ones.
      sum=$(awk -v p="$path" '$3 == p && length($1) == 64 { print $1 }' "$work/Release")
      fetch "$ubuntu/dists/$suite/$path" "$work/Packages.xz"
      echo "$sum  $work/Packages.xz" | sha256sum -c -s || fail "$suite's $path doesn't match its checksum"
      xz -dc "$work/Packages.xz" | awk '
        /^Package: / { p = $2 } /^Filename: / { f = $2 } /^SHA256: / { s = $2 }
        /^$/ { if (p) print p, f, s; p = "" } END { if (p) print p, f, s }' >> "$work/index"
    done
  done
  mkdir "$work/root"
  for package in $packages; do
    entry=$(awk -v p="$package" '$1 == p { e = $2 " " $3 } END { print e }' "$work/index")
    [ -n "$entry" ] || fail "Ubuntu 24.04 has no package $package"
    fetch "$ubuntu/${entry% *}" "$work/package.deb"
    echo "${entry#* }  $work/package.deb" | sha256sum -c -s || fail "$package doesn't match its checksum"
    (cd "$work" && ar x package.deb && tar -xf data.tar.* -C root && rm -f data.tar.* control.tar.* debian-binary package.deb)
  done
  mkdir -p /usr/include
  cp -a "$work/root/usr/lib/$triple" "$work/root/usr/lib/gcc" /usr/lib/
  cp -a "$work/root/usr/include/." /usr/include/
  # Where glibc programs name their loader, and glibc's linker scripts name its libraries.
  ln -sfn "/usr/lib/$triple/ld-linux-aarch64.so.1" /lib/ld-linux-aarch64.so.1
  ln -sfn "/usr/lib/$triple" "/lib/$triple"
  rm -rf "$work/root" "$work/index"
  touch "$marker"
fi

if [ ! -x "$toolchain/usr/bin/swift" ]; then
  echo "Installing Swift $swift_version (a 1.1 GB download)"
  name=swift-$swift_version-RELEASE-ubuntu24.04-aarch64.tar.gz
  url=https://download.swift.org/swift-$swift_version-release/ubuntu2404-aarch64/swift-$swift_version-RELEASE/$name
  fetch https://www.swift.org/keys/all-keys.asc "$work/swift.asc"
  gpg --import "$work/swift.asc" 2>/dev/null || true  # some old keys in it no longer import
  curl -fL --retry 3 -o "$work/$name" "$url" || fail "could not download $url"
  fetch "$url.sig" "$work/$name.sig"
  verify "$swift_key" "$work/$name.sig" "$work/$name" || fail "Swift's signature on $name is not valid"
  rm -rf "$toolchain.partial" && mkdir -p "$toolchain.partial"
  tar -xzf "$work/$name" -C "$toolchain.partial" --strip-components=1 --no-same-owner
  rm -rf "$toolchain" && mv "$toolchain.partial" "$toolchain"
fi
mkdir -p /usr/local/bin
for tool in swift swiftc; do ln -sf "$toolchain/usr/bin/$tool" "/usr/local/bin/$tool"; done

# Compiling, linking and running are what break when a library is missing; --version is not enough.
printf 'import Foundation\nprint("Swift works on", ProcessInfo.processInfo.operatingSystemVersionString)\n' > "$work/check.swift"
/usr/local/bin/swiftc "$work/check.swift" -o "$work/check" && "$work/check" || fail "Swift is installed but can't build a program"
/usr/local/bin/swift --version 2>&1 | head -1
