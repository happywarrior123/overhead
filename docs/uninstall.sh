#!/bin/bash
# Uninstalls Overhead: quits it and moves the app and everything it added to the Trash.
#   --keep-settings  keep settings, saved files, the Spotify sign-in and macOS permissions
#   --dry-run        only list what would be removed
#   --yes            don't ask first
set -uo pipefail

bundle_id='local.finch.desktop'
keep=0
dry=0
yes=0
for option in "$@"; do
  case "$option" in
    --keep-settings) keep=1 ;;
    --dry-run) dry=1 ;;
    --yes) yes=1 ;;
    *) printf 'Overhead uninstaller: unknown option %s\n' "$option" >&2; exit 2 ;;
  esac
done

[[ "$(/usr/bin/uname -s)" == 'Darwin' ]] || { printf 'Overhead uninstaller: this is for macOS.\n' >&2; exit 1; }
[[ "$(/usr/bin/id -u)" != 0 ]] || { printf 'Overhead uninstaller: run this without sudo.\n' >&2; exit 1; }
[[ -n "${HOME:-}" && -d "$HOME/Library" ]] || { printf 'Overhead uninstaller: no home folder found.\n' >&2; exit 1; }

identifier() {
  /usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$1/Contents/Info.plist" 2>/dev/null
}

library="$HOME/Library"
support="$library/Application Support"
items=()
add() { if [[ -e "$1" || -L "$1" ]]; then items+=("$1"); fi; }

# Apps and the screen saver are matched by their identifier, not just their name.
apps=()
for app in /Applications/Overhead.app "$HOME/Applications/Overhead.app"; do
  if [[ "$(identifier "$app")" == "$bundle_id" ]]; then apps+=("$app"); items+=("$app"); fi
done
saver="$library/Screen Savers/Overhead.saver"
if [[ "$(identifier "$saver")" == 'local.overhead.saver' ]]; then items+=("$saver"); fi
add "$support/Google/Chrome/NativeMessagingHosts/local.finch.bridge.json"
if [[ "$keep" == 0 ]]; then
  add "$support/Overhead"
  # "Finch" was Overhead's first name: only its own folders inside are removed.
  add "$support/Finch/Browser"
  add "$support/Finch/Sounds"
  add "$library/Caches/$bundle_id"
  add "$library/HTTPStorages/$bundle_id"
  add "$library/HTTPStorages/$bundle_id.binarycookies"
  add "$library/Saved Application State/$bundle_id.savedState"
  add "$library/WebKit/$bundle_id"
  add "$library/Preferences/$bundle_id.plist"
fi

if [[ ${#items[@]} == 0 ]]; then
  printf 'Overhead is not installed for this user.\n'
  exit 0
fi

printf 'These go to the Trash:\n'
printf '  %s\n' "${items[@]}"
if [[ "$keep" == 0 ]]; then printf 'Also removed: the saved Spotify sign-in and the macOS permissions given to Overhead.\n'; fi
if [[ "$dry" == 1 ]]; then exit 0; fi

if [[ "$yes" == 0 ]]; then
  answer=''
  read -r -p 'Uninstall Overhead? [y/N] ' answer || true
  case "$answer" in
    y|Y|yes|Yes|YES) ;;
    *) printf 'Nothing was changed.\n'; exit 0 ;;
  esac
fi

# Overhead puts your menu bar and sound settings back when it quits, so give it time to.
for app in ${apps[@]+"${apps[@]}"}; do
  program="$app/Contents/MacOS/Overhead"
  /usr/bin/pkill -TERM -U "$(/usr/bin/id -u)" -f "^$program" 2>/dev/null || continue
  for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
    /usr/bin/pgrep -U "$(/usr/bin/id -u)" -f "^$program" >/dev/null 2>&1 || break
    /bin/sleep 0.25
  done
  if /usr/bin/pgrep -U "$(/usr/bin/id -u)" -f "^$program" >/dev/null 2>&1; then
    printf 'Overhead is still running. Quit it, then run this again. Nothing was removed.\n' >&2
    exit 1
  fi
done

failed=0
# /usr/bin/trash comes with macOS 15, which Overhead needs anyway.
for item in "${items[@]}"; do
  if [[ -e "$item" || -L "$item" ]] && ! /usr/bin/trash "$item"; then
    printf 'Could not move to the Trash: %s\n' "$item" >&2
    failed=1
  fi
done

if [[ "$keep" == 0 ]]; then
  /usr/bin/defaults delete "$bundle_id" >/dev/null 2>&1 || true
  while /usr/bin/security delete-generic-password -s local.finch.spotify >/dev/null 2>&1; do :; done
  /usr/bin/tccutil reset All "$bundle_id" >/dev/null 2>&1 || true
  /bin/rmdir "$support/Finch" 2>/dev/null || true
fi

if [[ "$failed" == 1 ]]; then
  printf 'Drag the items above to the Trash yourself to finish.\n' >&2
  exit 1
fi
printf 'Overhead is uninstalled. Empty the Trash to delete it for good.\n'
