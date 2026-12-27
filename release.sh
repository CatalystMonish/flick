#!/bin/zsh
# Builds build/Flick.dmg for other people: signed with your Developer ID and checked by Apple (notarized).
# Needs a saved notary sign-in, made once with: xcrun notarytool store-credentials flick --apple-id <you> --team-id <team>
#   NOTARY_PROFILE=flick ./release.sh
set -e
cd ${0:A:h}
profile=${NOTARY_PROFILE:?Set NOTARY_PROFILE to the name of your saved notary sign-in}
id=${SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk '/Developer ID Application/{print $2; exit}')}
[[ -n $id ]] || { echo "No Developer ID certificate found."; exit 1 }
app=build/Flick.app dmg=build/Flick.dmg tmp=$(mktemp -d)
trap 'rm -rf $tmp' EXIT

notarize() {
  local out; out=$(xcrun notarytool submit $1 --keychain-profile $profile --wait 2>&1) || { echo $out; exit 1 }
  if [[ $out != *"status: Accepted"* ]]; then
    echo $out; xcrun notarytool log $(echo $out | awk '/^ *id:/{print $2; exit}') --keychain-profile $profile; exit 1
  fi
  echo "Apple accepted ${1:t}"
}

RELEASE=1 SIGN_IDENTITY=$id ./package.sh
ditto -c -k --keepParent $app $tmp/Flick.zip
notarize $tmp/Flick.zip
xcrun stapler staple -q $app
mkdir $tmp/disk; ditto $app $tmp/disk/Flick.app; ln -s /Applications $tmp/disk/Applications
rm -f $dmg; hdiutil create -quiet -volname Flick -srcfolder $tmp/disk -format UDZO $dmg
codesign --force --timestamp -s $id $dmg
notarize $dmg
xcrun stapler staple -q $dmg
du -h $dmg; shasum -a 256 $dmg
