#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

BUILD_DIR="${BUILD_DIR:-build}"
APP_PATH="$BUILD_DIR/Build/Products/Release-iphoneos/Aizex.app"
IPA_PATH="$ROOT_DIR/Aizex-unsigned.ipa"

xcodebuild \
  -project Aizex.xcodeproj \
  -scheme Aizex \
  -configuration Release \
  -sdk iphoneos \
  -destination 'generic/platform=iOS' \
  -derivedDataPath "$BUILD_DIR" \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  build

if [[ ! -d "$APP_PATH" ]]; then
  echo "构建产物不存在：$APP_PATH" >&2
  exit 1
fi

rm -rf Payload "$IPA_PATH"
mkdir -p Payload
cp -R "$APP_PATH" Payload/
zip -qry "$IPA_PATH" Payload
rm -rf Payload

echo "已生成未签名 IPA：$IPA_PATH"
