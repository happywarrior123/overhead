#!/bin/bash
set -euo pipefail
umask 077

release_url='https://github.com/happywarrior123/overhead/releases/download/v0.49.0/Overhead-0.49.0-Mac-arm64.zip'
release_sha256='2c560f4bd383e8f5cefe8b756e14844dbe99acb5a49e84cddd12d4c11ae3160c'
bundle_id='local.finch.desktop'

fail() {
  printf 'Overhead installer: %s\n' "$*" >&2
  exit 1
}

[[ "$(/usr/bin/uname -s)" == 'Darwin' ]] || fail 'Overhead requires macOS.'
[[ "$(/usr/bin/uname -m)" == arm64 || "$(/usr/sbin/sysctl -n hw.optional.arm64 2>/dev/null || true)" == 1 ]] ||
  fail 'This download requires Apple silicon. For Intel, build from source at https://github.com/happywarrior123/overhead#build-from-source.'

macos_version="$(/usr/bin/sw_vers -productVersion)"
[[ "${macos_version%%.*}" -ge 15 ]] || fail 'Overhead requires macOS 15 or later.'

app_dir="$HOME/Applications"
target="$app_dir/Overhead.app"
if [[ -e /Applications/Overhead.app && ! -e "$target" && -w /Applications ]]; then
  app_dir=/Applications
  target="$app_dir/Overhead.app"
fi

/bin/mkdir -p "$app_dir"
lock="$app_dir/.overhead-install.lock"
/bin/mkdir "$lock" 2>/dev/null || fail "Another installation is active, or $lock is left over from an interrupted run."
work=''
backup=''
keep_backup=0

cleanup() {
  if [[ "$keep_backup" == 1 && -e "$backup" && ! -e "$target" && ! -L "$target" ]]; then
    if ! /bin/mv "$backup" "$target"; then
      printf 'Previous app is backed up at %s\n' "$backup" >&2
      /bin/rmdir "$lock"
      return
    fi
  fi
  if [[ -n "$work" ]]; then /bin/rm -rf "$work"; fi
  /bin/rmdir "$lock"
}

trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

work="$(/usr/bin/mktemp -d "$app_dir/.overhead-install.XXXXXXXX")"
backup="$work/previous.app"

bundle_identifier() {
  /usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$1/Contents/Info.plist" 2>/dev/null
}

if [[ -e "$target" || -L "$target" ]]; then
  [[ ! -L "$target" && -d "$target" && "$(bundle_identifier "$target")" == "$bundle_id" ]] ||
    fail "A different item already exists at $target."
fi

printf 'Downloading Overhead for Apple silicon…\n'
archive="$work/Overhead.zip"
/usr/bin/curl --proto =https --proto-redir =https --fail --silent --show-error --location --output "$archive" "$release_url"
digest="$(/usr/bin/shasum -a 256 "$archive")"
[[ "${digest%% *}" == "$release_sha256" ]] || fail 'The download did not match the published checksum.'

/usr/bin/ditto -x -k "$archive" "$work"
new_app="$work/Overhead.app"
[[ "$(bundle_identifier "$new_app")" == "$bundle_id" ]] || fail 'The archive did not contain the expected Overhead app.'
/usr/bin/codesign --verify --deep --strict "$new_app" || fail 'The app failed signature verification.'

if [[ -e "$target" ]]; then
  keep_backup=1
  /bin/mv "$target" "$backup"
fi

/bin/mv "$new_app" "$target"
keep_backup=0
printf 'Installed Overhead at %s\n' "$target"
/usr/bin/open "$target" || fail 'Overhead is installed. Open it from Applications to finish setup.'
printf 'In Overhead, open Settings → General → Setup and permissions for any features you want to enable.\n'
