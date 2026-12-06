#!/bin/bash
# Run in a logged-in macOS GUI session. Uses a temporary app with its own bundle ID.
set -euo pipefail
cd "$(dirname "$0")/.."
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/kanshan-login-entry.XXXXXX")
trap 'rm -rf -- "$test_dir"' EXIT
contents="$test_dir/LoginEntryTests.app/Contents"
mkdir -p "$contents/MacOS"
ln -s "$PWD/RuntimeResources" "$contents/Resources"
executable="$contents/MacOS/LoginEntryTests"
plist="$contents/Info.plist"
plutil -create xml1 "$plist"
plutil -insert CFBundleIdentifier -string "local.kanshan.login-entry-test.$(uuidgen)" "$plist"
plutil -insert CFBundleExecutable -string LoginEntryTests "$plist"
plutil -insert CFBundlePackageType -string APPL "$plist"
sources=()
for f in Sources/*.swift; do
    case "$f" in
        Sources/main.swift|Sources/Menu.swift|Sources/Debug.swift|Sources/*Acceptance.swift|Sources/*Checks.swift) continue ;;
    esac
    sources+=("$f")
done
xcrun swiftc -module-cache-path "$test_dir/ModuleCache" \
    "${sources[@]}" \
    Tests/LoginEntryTests.swift -o "$executable"
unset KANSHAN_LOGIN_SERVICE_URL
"$executable" missing
plutil -insert KanshanAllowLoginSkip -bool false "$plist"
"$executable" disabled
plutil -replace KanshanAllowLoginSkip -bool true "$plist"
"$executable" ignored-true
