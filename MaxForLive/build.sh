#!/bin/sh
set -eu
cd "$(dirname "$0")"
mkdir -p build
compile() {
    xcrun clang++ -arch arm64 -arch x86_64 -mmacosx-version-min=11.7.10 \
        -std=c++17 -fobjc-arc -Wall -O2 "$1" -framework CoreMIDI -framework AudioUnit -framework CoreAudio -framework Foundation -o "$2"
}
compile Hardware.mm build/cv-router
if [ -n "${SIGN_IDENTITY:-}" ]; then
    codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" build/cv-router
else
    codesign --force --options runtime --sign - build/cv-router
fi
codesign --verify --strict --all-architectures build/cv-router
if [ "${1:-}" = test ]; then
    compile test.mm build/test
    build/test
fi
