#!/bin/sh
set -eu
cd "$(/usr/bin/dirname "$0")"
helper=build/cv-router
/usr/bin/xcrun lipo "$helper" -verify_arch arm64
/usr/bin/xcrun lipo "$helper" -verify_arch x86_64
/usr/bin/codesign --verify --strict --all-architectures "$helper"

stage=$(/usr/bin/mktemp -d build/package.XXXXXXXX)
trap '/bin/rm -rf "$stage"' EXIT
folder="$stage/CV Router"
/bin/mkdir -p "$folder/build"
/usr/bin/install -m 755 "$helper" "$folder/build/cv-router"
/bin/cp 'CV Router.amxd' cv-router-control-v13.js cv-router-host-v13.js ../LICENSE.md Setup.txt "$folder/"
archive="$PWD/../CV-Router.zip"
(cd "$stage" && /usr/bin/zip -q -X -r CV-Router.zip 'CV Router')
/bin/mv "$stage/CV-Router.zip" "$archive"
echo "$archive"
