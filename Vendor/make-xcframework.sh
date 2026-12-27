#!/bin/zsh
# Trims the official whisper.cpp XCFramework to Apple silicon macOS only.
# usage: make-xcframework.sh <path to unzipped whisper.xcframework>
set -e
here=${0:A:h}; tmp=$(mktemp -d); f=$1/macos-arm64_x86_64/whisper.framework
ditto $f $tmp/whisper.framework
lipo $f/Versions/A/whisper -thin arm64 -output $tmp/whisper.framework/Versions/A/whisper
[[ -e $here/whisper.xcframework ]] && mv $here/whisper.xcframework $tmp/old.xcframework
xcodebuild -create-xcframework -framework $tmp/whisper.framework -output $here/whisper.xcframework
