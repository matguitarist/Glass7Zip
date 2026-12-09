#!/bin/sh
# Replaces Vendor/7zip/7zz with an official 7-Zip console build for macOS.
#
#   Scripts/update-7zz.sh <version> <sha256>
#   Scripts/update-7zz.sh 2604 bee04358cbcbc7106273cee0e8d72916db2696c48067a3538c34d8cd6fd16578
#
# The version is 7-Zip's compact form (26.04 -> 2604). The SHA-256 is that of
# 7z<version>-mac.tar.xz; the download is refused when it does not match.
set -eu

version="${1:?usage: $0 <version, e.g. 2604> <sha256 of 7z<version>-mac.tar.xz>}"
expected="${2:?usage: $0 <version> <sha256>}"

dotted="$(printf '%s' "$version" | sed -E 's/^([0-9]+)([0-9]{2})$/\1.\2/')"
url="https://github.com/ip7z/7zip/releases/download/$dotted/7z$version-mac.tar.xz"
root="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

echo "Downloading $url"
curl -fsSL -o "$work/7z.tar.xz" "$url"

actual="$(shasum -a 256 "$work/7z.tar.xz" | cut -d' ' -f1)"
if [ "$actual" != "$expected" ]; then
    echo "SHA-256 mismatch: expected $expected, got $actual" >&2
    exit 1
fi

mkdir "$work/x"
tar -xJf "$work/7z.tar.xz" -C "$work/x"
install -m 755 "$work/x/7zz" "$root/Vendor/7zip/7zz"
install -m 644 "$work/x/License.txt" "$root/Vendor/7zip/License.txt"
"$root/Vendor/7zip/7zz" | sed -n 2p
