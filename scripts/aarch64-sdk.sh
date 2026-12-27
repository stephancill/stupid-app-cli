#!/bin/sh
# Downloads the iOS device SDK for stupid-app from stupid simulator's public store and imports it on
# an aarch64 Linux host. Needs swift and stupid-app on PATH, and about 2 GB free while it runs.
#
#   sh aarch64-sdk.sh
#
# The store's SDK was exported for x86-64 hosts. Only its three Darwin tools (ld64.lld, libtool,
# dsymutil) are host programs, so this swaps in the aarch64 build of the same pinned release
# (Sources/SDKCore/DarwinTools.swift) and updates the manifest to match. `sdk import` then checks
# every file against that manifest as usual.
set -eu

store=${STUPIDSIM_PUBLIC_STORE:-https://stupidsim-store.stupidtech.net}
from=x86_64-unknown-linux-gnu
to=aarch64-unknown-linux-gnu
tools=https://github.com/xtool-org/darwin-tools-linux-llvm/releases/download/v1.1.0/toolset
from_tools_sha=a5166f2d56ac45707e5ef2f3c20a41a94af8ef0c0456354224dd08656e874188
to_tools_sha=a6fc628a1db47ff6f209d32e66aec72eb77112d3f0b1ac1fcf5f6af7f34a9d08

fail() { echo "aarch64-sdk: $*" >&2; exit 1; }
[ "$(uname -m)" = aarch64 ] || fail "this host is $(uname -m); scripts/cloud-setup.sh sets up x86-64"
for tool in swift stupid-app curl tar zstd; do
  command -v "$tool" >/dev/null || fail "$tool is not on PATH"
done

if swift sdk list 2>/dev/null | grep -qx stupid-app-ios; then
  echo "The device SDK is already installed. To replace it, run 'swift sdk remove stupid-app-ios' first."
  exit 0
fi

# On disk, not in /tmp, which may be memory. stupid-app unpacks the SDK in TMPDIR too.
work=$(mktemp -d /var/tmp/aarch64-sdk.XXXXXX)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' INT TERM
export TMPDIR="$work"

entry=$(curl -fsSL --retry 3 "$store/sdks/current.txt" | grep "^stupid-app-ios-arm64-apple-ios-$from=") \
  || fail "the store lists no device SDK for $from"
name=${entry%%=*}
echo "Downloading $name"
curl -fsSL --retry 3 -o "$work/sdk.tar.zst" "$store/sdks/$name.artifactbundle.tar.zst"
echo "${entry#*=}  $work/sdk.tar.zst" | sha256sum -c >/dev/null || fail "the SDK doesn't match its checksum"
curl -fsSL --retry 3 -o "$work/tools.tar.gz" "$tools-aarch64.tar.gz"
echo "$to_tools_sha  $work/tools.tar.gz" | sha256sum -c >/dev/null || fail "the Darwin tools don't match their checksum"

mkdir "$work/sdk" "$work/tools"
zstd -dc "$work/sdk.tar.zst" | tar -xf - -C "$work/sdk" 2>/dev/null
tar -xzf "$work/tools.tar.gz" -C "$work/tools"
rm "$work/sdk.tar.zst" "$work/tools.tar.gz"
bundle="$work/sdk/$name.artifactbundle"
[ -f "$bundle/sdk-manifest.json" ] || fail "the SDK archive has no $name.artifactbundle"
grep -q "$from_tools_sha" "$bundle/sdk-manifest.json" \
  || fail "the store's SDK has other Darwin tools than this script knows; update it with Sources/SDKCore/DarwinTools.swift"

# The manifest holds each file's SHA-256, so a changed file's old sum is replaced with its new one.
sum() { sha256sum "$1" | cut -d' ' -f1; }
edits="s/$from/$to/g;s/toolset-x86_64/toolset-aarch64/g;s/$from_tools_sha/$to_tools_sha/g"
for file in toolset/bin/ld64.lld toolset/bin/libtool toolset/bin/dsymutil info.json; do
  old=$(sum "$bundle/$file")
  if [ "$file" = info.json ]; then
    sed -i "s/$from/$to/g" "$bundle/$file"
  else
    cp "$work/tools/bin/${file##*/}" "$bundle/$file"
    chmod 755 "$bundle/$file"
  fi
  edits="$edits;s/$old/$(sum "$bundle/$file")/g"
done
sed -i "$edits" "$bundle/sdk-manifest.json"

converted=$(echo "$name" | sed "s/$from/$to/")
mv "$bundle" "$work/sdk/$converted.artifactbundle"
tar -cf - -C "$work/sdk" "$converted.artifactbundle" | zstd -q -T0 -1 -o "$work/$converted.artifactbundle.tar.zst"
rm -rf "$work/sdk" "$work/tools"
stupid-app sdk import "$work/$converted.artifactbundle.tar.zst"
