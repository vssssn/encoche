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
# Signature : identité stable si elle existe (macOS garde alors les autorisations d'une version à l'autre),
# sinon signature ad hoc. La clé reste hors du dépôt.
SIGN_DIR="$HOME/Library/Application Support/Encoche-signing"
KC="$SIGN_DIR/encoche-signing.keychain-db"
if [[ -f "$KC" && -f "$SIGN_DIR/kcpass" ]]; then
  security unlock-keychain -p "$(cat "$SIGN_DIR/kcpass")" "$KC"
  # Ajoute temporairement le trousseau de signature à la liste, puis remet la liste exacte d'avant.
  OLD=()
  while IFS= read -r l; do
    l="${l#"${l%%[![:space:]]*}"}"; l="${l#\"}"; l="${l%\"}"
    [[ -n "$l" ]] && OLD+=("$l")
  done < <(security list-keychains -d user)
  restore() { security list-keychains -d user -s "${OLD[@]}"; }
  trap restore EXIT
  security list-keychains -d user -s "${OLD[@]}" "$KC"
  ID=$(security find-identity "$KC" | awk '/Encoche Signing/ {print $2; exit}')
  codesign --force --deep --sign "$ID" "$APP"
  restore
  trap - EXIT
else
  codesign --force --deep --sign - "$APP"
fi
mkdir -p dist
rm -f dist/Encoche.zip
ditto -c -k --keepParent "$APP" dist/Encoche.zip
echo "OK → $APP et dist/Encoche.zip"
