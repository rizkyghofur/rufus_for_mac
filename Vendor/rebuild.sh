#!/bin/sh
# Run on an Apple Silicon Mac with Xcode and Rosetta for the Intel probes.
set -eu
vendor=$(cd "$(dirname "$0")" && pwd)
dest=${1:-"$vendor/../Rufus/Boot"}
mkdir -p "$dest"
dest=$(cd "$dest" && pwd)
(cd "$vendor" && shasum -a 256 -c SHA256SUMS)
temp=$(mktemp -d /tmp/rufus-tools.XXXXXXXX)
trap 'rm -rf "$temp"' EXIT
cd "$temp"
for f in ext.tar.gz ntfs.tgz wim.tar.gz rufus.tar.gz sl6.tar.xz refs.tgz hive.tgz; do
    tar -xf "$vendor/$f"
done
cp "$vendor/no-packages" .
for tool in ntfs wim ext refs hive; do
    echo "Building $tool"
    sh "$vendor/build-$tool.sh" || {
        for f in */*.out; do echo "$f"; tail -15 "$f"; done
        exit 1
    }
done
sh "$vendor/package.sh" "$dest"
echo "Built boot components in $dest"
