#!/bin/zsh
# Builds build/Flick.app, signed with your Developer ID if you have one.
# Without one it is signed for this Mac only, which is fine for your own use. Set SIGN_IDENTITY to choose ("-" is for this Mac only).
set -e
cd ${0:A:h}
./build.sh
id=${SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk '/Developer ID Application/{print $2; exit}')}
app=build/Flick.app
rm -rf $app; mkdir -p $app/Contents/{MacOS,Resources,Frameworks}
cp .build/release/Flick $app/Contents/MacOS/Flick
cp Resources/Info.plist $app/Contents/Info.plist
ditto Vendor/whisper.xcframework/macos-arm64/whisper.framework $app/Contents/Frameworks/whisper.framework
rm -rf $app/Contents/Frameworks/whisper.framework/{Headers,Modules} $app/Contents/Frameworks/whisper.framework/Versions/A/{Headers,Modules}
if [[ ! build/Flick.icns -nt Resources/icon.png ]]; then
  set=build/Flick.iconset; rm -rf $set; mkdir -p $set
  for n in 16 32 128 256 512; do
    sips -z $n $n Resources/icon.png --out $set/icon_${n}x$n.png >/dev/null
    sips -z $((n * 2)) $((n * 2)) Resources/icon.png --out $set/icon_${n}x$n@2x.png >/dev/null
  done
  iconutil -c icns $set -o build/Flick.icns
fi
cp Resources/mark.png $app/Contents/Resources/mark.png
cp build/Flick.icns $app/Contents/Resources/Flick.icns
cp LICENSE Vendor/LICENSE-whisper.cpp $app/Contents/Resources/
strip -x $app/Contents/MacOS/Flick 2>/dev/null || true
id=${id:--}
# The hardened runtime only loads libraries from the same team, and without a certificate there is no team.
[[ $id == - ]] && hard=() || hard=(--options runtime)
# Apple only accepts releases with its own time stamp, which needs the internet.
[[ -n $RELEASE ]] && stamp=--timestamp || stamp=--timestamp=none
codesign --force $hard $stamp -s $id $app/Contents/Frameworks/whisper.framework
codesign --force $hard $stamp --entitlements Resources/Flick.entitlements -s $id $app
codesign --verify --strict $app && du -sh $app
