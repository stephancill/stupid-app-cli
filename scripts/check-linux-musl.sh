#!/bin/sh
# Checks a package from build-linux-musl.sh on Alpine Linux itself, with nothing installed:
#   sh check-linux-musl.sh <package.tar.gz> <version>
set -eu
package=$1
version=$2
[ -f /etc/alpine-release ] || { echo "run this on Alpine Linux" >&2; exit 2; }
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
tar -xzf "$package" -C "$work"
cd "$work"

reported=$(./stupid-app --version | head -1)
[ "$reported" = "stupid-app $version" ] || { echo "reports '$reported', expected 'stupid-app $version'" >&2; exit 1; }
echo "$reported"

# doctor exits non-zero here, without a Swift toolchain or an SDK. Its TLS and signing checks are the
# ones that exercise the statically linked OpenSSL and swift-crypto.
HOME="$work/home" ./stupid-app doctor > doctor.txt 2>&1 || true
cat doctor.txt
for name in "Native signing trust" "Native CoreDevice TLS"; do
  grep -qF "[PASS] $name:" doctor.txt || { echo "doctor: '$name' did not pass" >&2; exit 1; }
done

# The compiler plugin protocol: an 8-byte little-endian length, then JSON.
request='{"getCapability":{"capability":{"protocolVersion":7}}}'
reply=$({ printf "\\$(printf %o ${#request})\\0\\0\\0\\0\\0\\0\\0"; printf %s "$request"; } \
  | ./stupid-app-macros | tail -c +9)
echo "stupid-app-macros: $reply"
case "$reply" in
  *getCapabilityResult*) ;;
  *) echo "stupid-app-macros did not answer the compiler's handshake" >&2; exit 1 ;;
esac
