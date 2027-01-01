#!/bin/sh
set -eu

root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
version=2026.12.2
machine=$(uname -m)

case "$machine" in
  arm64)
    arch=arm64
    hash=9a01239dc2fbdb1af4b7ea7230db612069ae2e6a2ca4466ee70e18b04b7156e3
    ;;
  x86_64)
    arch=amd64
    hash=f64432dc7b116f78f70853900cc2bb2fd8bc2d9b38acd704b23dcdce2cacfa97
    ;;
  *)
    printf 'Unsupported Mac architecture: %s\n' "$machine" >&2
    exit 1
    ;;
esac

temp=$(mktemp -d)
trap 'rm -f "$temp/cloudflared.tgz" "$temp/cloudflared"; rmdir "$temp"' EXIT
url="https://github.com/cloudflare/cloudflared/releases/download/$version/cloudflared-darwin-$arch.tgz"
curl -L --fail --silent --show-error "$url" -o "$temp/cloudflared.tgz"
actual=$(shasum -a 256 "$temp/cloudflared.tgz" | cut -d ' ' -f 1)
if [ "$actual" != "$hash" ]; then
  printf 'Cloudflared checksum mismatch for %s\n' "$arch" >&2
  exit 1
fi

tar -xzf "$temp/cloudflared.tgz" -C "$temp" cloudflared
mkdir -p "$root/app/Raindrops.app/Contents/Resources"
install -m 755 "$temp/cloudflared" "$root/app/Raindrops.app/Contents/Resources/cloudflared"
printf 'Bundled verified Cloudflared %s (%s)\n' "$version" "$arch"
