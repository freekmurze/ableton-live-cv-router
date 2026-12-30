#!/bin/sh
set -eu
cd "$(dirname "$0")"
mkdir -p build
compile() {
    xcrun clang++ -std=c++17 -fobjc-arc -Wall -O2 "$1" -framework CoreMIDI -framework AudioUnit -framework CoreAudio -framework Foundation -o "$2"
}
compile Hardware.mm build/cv-router
if [ "${1:-}" = test ]; then
    compile test.mm build/test
    build/test
fi
