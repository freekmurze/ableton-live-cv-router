#!/bin/sh
set -eu
cd "$(dirname "$0")"
helper=build/cv-router
xcrun lipo "$helper" -verify_arch arm64 x86_64
codesign --verify --strict --all-architectures "$helper"

stage=$(mktemp -d build/package.XXXXXXXX)
trap 'rm -rf "$stage"' EXIT
folder="$stage/CV Router"
mkdir -p "$folder/build"
install -m 755 "$helper" "$folder/build/cv-router"
cp 'CV Router.amxd' cv-router-control-v13.js cv-router-host-v13.js ../LICENSE.md Setup.txt "$folder/"
archive="$PWD/../CV-Router.zip"
(cd "$stage" && /usr/bin/zip -q -X -r CV-Router.zip 'CV Router')
mv "$stage/CV-Router.zip" "$archive"
echo "$archive"
