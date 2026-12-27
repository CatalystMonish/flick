#!/bin/zsh
# Compiles Flick. Prints only errors.
cd ${0:A:h}
# SwiftUI's macros only come with the full Xcode.
if [[ ${DEVELOPER_DIR:-$(xcode-select -p 2>/dev/null)} != *.app* ]]; then
  echo "Flick needs Xcode 27. The command line tools alone can't build it."
  echo "Have it already? Run: sudo xcode-select -s /Applications/Xcode.app"
  exit 1
fi
swift build -c release 2>&1 | sed -E $'s,\x1b(\[[0-9;]*m|\]8;;[^\x1b]*\x1b..),,g' | grep -E "error:|Build|Compiling" | grep -v "macro expansion" | sort -u | tail -${1:-30}
exit ${pipestatus[1]}
