#!/bin/zsh
set -eu
cd "$(dirname "$0")"
# ./build.sh [app path]             the app as installed, without test code
# ./build.sh --tests [app path]     a test build: adds Tests/*.swift and its own bundle id
#                                   (local.finch.desktop.tests), so tests never read or change
#                                   your real settings
tests=false
if [[ "${1:-}" == "--tests" ]]; then tests=true; shift; fi
app="${1:-../Overhead.app}"
sources=(*.swift)
flags=()
if $tests; then sources+=(Tests/*.swift); flags+=(-D OVERHEAD_TESTS); fi
mkdir -p "$app/Contents/MacOS"
obj="$(mktemp -d)"
trap '/bin/rm -f "$obj/AppEQ.o" "$obj/SaverPreview.o"; rmdir "$obj"' EXIT
xcrun clang -fobjc-arc -O2 -mmacosx-version-min=15.0 -c AppEQ.m -o "$obj/AppEQ.o"
xcrun clang -fobjc-arc -O2 -mmacosx-version-min=15.0 -c Saver/SaverPreview.m -o "$obj/SaverPreview.o"
swiftc -import-objc-header AppBridge.h "$obj/AppEQ.o" "$obj/SaverPreview.o" -framework ScreenSaver -framework Accelerate -framework IOBluetooth -O -Xlinker -dead_strip -swift-version 5 -target "$(uname -m)-apple-macos15.0" -module-cache-path "${TMPDIR:-/tmp}/finch-swift-cache" "${flags[@]}" "${sources[@]}" -o "$app/Contents/MacOS/Overhead"
# The installed app doesn't need its local symbol names (crash reports still name functions).
if ! $tests; then strip -x "$app/Contents/MacOS/Overhead"; fi
mkdir -p "$app/Contents/Resources"
cp Overhead.icns "$app/Contents/Resources/"
cp Info.plist "$app/Contents/Info.plist"
if $tests; then
  /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier local.finch.desktop.tests" -c "Set :CFBundleName Overhead Tests" "$app/Contents/Info.plist"
fi
# System Now Playing helper, hosted by /usr/bin/perl at runtime (see NowPlaying/OverheadNowPlaying.m).
xcrun clang -fobjc-arc -O2 -mmacosx-version-min=15.0 -dynamiclib -framework Foundation NowPlaying/OverheadNowPlaying.m -o "$app/Contents/Resources/OverheadNowPlaying.dylib"
cp NowPlaying/overhead-nowplaying.pl "$app/Contents/Resources/"
# A synced Documents folder (iCloud Drive and other File Providers) tags files with Finder info,
# which codesign refuses ("resource fork, Finder information, or similar detritus not allowed").
xattr -cr "$app" 2>/dev/null || true
codesign --force --sign - "$app/Contents/Resources/OverheadNowPlaying.dylib"
saver="$app/Contents/Resources/Overhead.saver"
mkdir -p "$saver/Contents/MacOS"
xcrun clang -O2 -fobjc-arc -mmacosx-version-min=15.0 -bundle -framework AppKit -framework ScreenSaver -framework QuartzCore -framework CoreImage -framework ImageIO Saver/OverheadSaver.m -o "$saver/Contents/MacOS/OverheadSaver"
cp Saver/Info.plist "$saver/Contents/Info.plist"
xattr -cr "$saver" 2>/dev/null || true
codesign --force --sign - "$saver"
# Sign with a stable identity when one exists, so macOS permissions (Accessibility, Keychain)
# survive rebuilds. Ad-hoc signatures change with every build and reset those grants.
identity="${OVERHEAD_SIGN_IDENTITY:-$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Apple Development|Developer ID Application/ {print $2; exit}')}"
xattr -cr "$app" 2>/dev/null || true
# iCloud Drive can tag the files again right after they're cleared. If codesign refuses them,
# sign a clean copy outside the synced folder and put it back.
if ! codesign --force --sign "${identity:--}" "$app" 2>/dev/null; then
  clean="$(mktemp -d "${TMPDIR:-/tmp}/overhead-sign.XXXXXX")"
  ditto --noextattr --norsrc "$app" "$clean/Overhead.app"
  xattr -cr "$clean/Overhead.app" 2>/dev/null || true
  codesign --force --sign "${identity:--}" "$clean/Overhead.app"
  rm -rf "$app"
  ditto --noextattr --norsrc "$clean/Overhead.app" "$app"
  rm -rf "$clean"
fi
# An ad-hoc app loses its Accessibility access, and with it the volume and brightness keys.
if [ -n "$identity" ] && codesign -dv "$app" 2>&1 | grep -q "Signature=adhoc"; then
  echo "error: $app is ad-hoc signed although \"$identity\" is available" >&2
  exit 1
fi
