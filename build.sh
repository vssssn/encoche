#!/bin/zsh
# Compile Encoche (Apple Silicon + Intel) et produit build/Encoche.app et dist/Encoche.zip
set -e
cd "$(dirname "$0")"
swift build -c release --triple arm64-apple-macosx14.0
swift build -c release --triple x86_64-apple-macosx14.0
BIN=.build/Encoche-universal
lipo -create -output "$BIN" .build/arm64-apple-macosx/release/Encoche .build/x86_64-apple-macosx/release/Encoche
APP=build/Encoche.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/hooks"
cp "$BIN" "$APP/Contents/MacOS/Encoche"
cp Info.plist "$APP/Contents/"
cp AppIcon.icns "$APP/Contents/Resources/"
cp hooks/*.py "$APP/Contents/Resources/hooks/"
codesign --force --deep --sign - "$APP"
mkdir -p dist
rm -f dist/Encoche.zip
ditto -c -k --keepParent "$APP" dist/Encoche.zip
echo "OK → $APP et dist/Encoche.zip"
