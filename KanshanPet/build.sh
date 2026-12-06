#!/bin/bash
set -eu
cd "$(dirname "$0")"
mode=${1:-release}
flags=(-O)
name=${KANSHAN_APP_NAME:-看山不摸鱼源码开发版}
case "$mode" in
  debug) flags+=(-D DEBUG); name+=调试版 ;;
  release) ;;
  *) echo '用法：./build.sh [release|debug]' >&2; exit 2 ;;
esac
mkdir -p dist
staging=$(mktemp -d "$PWD/dist/.build-XXXXXX")
trap 'rm -rf "$staging"' EXIT
bundle="$staging/$name.app/Contents"
mkdir -p "$bundle/MacOS"
python=${PYTHON:-python3}
if ! "$python" -c 'import PIL' 2>/dev/null && [[ -z ${PYTHON:-} && -x /opt/anaconda3/bin/python3 ]]; then
  python=/opt/anaconda3/bin/python3
fi
arch=${TARGET_ARCH:-$(uname -m)}
bundle_id="local.kanshan.pet.source"
if [[ "$mode" == debug ]]; then bundle_id+=".debug"; fi
KANSHAN_BUNDLE_ID="$bundle_id" KANSHAN_V07_CANDIDATE=1 "$python" pack.py "$bundle/Resources" "$mode" "$name"
xcrun swiftc -target "${arch}-apple-macos13.0" "${flags[@]}" Sources/*.swift -o "$bundle/MacOS/KanshanPet"
codesign --force --sign "${KANSHAN_SIGN_IDENTITY:--}" "$staging/$name.app"
codesign --verify --strict "$staging/$name.app"
if [[ -e "dist/$name.app" ]]; then mv "dist/$name.app" "$staging/previous.app"; fi
if ! mv "$staging/$name.app" dist/; then
  if [[ -e "$staging/previous.app" ]]; then mv "$staging/previous.app" "dist/$name.app"; fi
  exit 1
fi
