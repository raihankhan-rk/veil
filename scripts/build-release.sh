#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="${VERSION:-1.0.0}"
BUILD_NUMBER="${BUILD_NUMBER:-1}"
OUT_DIR="${OUT_DIR:-$ROOT_DIR/dist}"
DOWNLOAD_BASE_URL="${DOWNLOAD_BASE_URL:-https://github.com/raihankhan-rk/veil/releases/download/v${VERSION}}"
ED_PRIVATE_KEY_FILE="${ED_PRIVATE_KEY_FILE:-}"
RELEASE_NOTES="${RELEASE_NOTES:-Bug fixes and improvements.}"

"$ROOT_DIR/scripts/build-app.sh"

ZIP_NAME="Veil-${VERSION}.zip"
DMG_NAME="Veil-${VERSION}.dmg"
ZIP_PATH="$OUT_DIR/$ZIP_NAME"
DMG_PATH="$OUT_DIR/$DMG_NAME"

echo "==> Creating Sparkle archive $ZIP_PATH..."
rm -f "$ZIP_PATH" "$DMG_PATH"
ditto -c -k --sequesterRsrc --keepParent "$OUT_DIR/Veil.app" "$ZIP_PATH"

echo "==> Creating DMG installer $DMG_PATH..."
DMG_STAGE="$(mktemp -d)"
cp -R "$OUT_DIR/Veil.app" "$DMG_STAGE/Veil.app"
ln -s /Applications "$DMG_STAGE/Applications"
hdiutil create -volname "Veil" -srcfolder "$DMG_STAGE" -ov -format UDZO "$DMG_PATH" >/dev/null
rm -rf "$DMG_STAGE"

ZIP_SIZE="$(stat -f%z "$ZIP_PATH")"
ED_SIG_ATTR=""

SIGN_UPDATE="$ROOT_DIR/.build/artifacts/sparkle/Sparkle/bin/sign_update"
if [[ -n "$ED_PRIVATE_KEY_FILE" && -f "$ED_PRIVATE_KEY_FILE" ]]; then
    echo "==> Signing $ZIP_NAME with Sparkle EdDSA..."
    SIG_OUTPUT="$("$SIGN_UPDATE" --ed-key-file "$ED_PRIVATE_KEY_FILE" "$ZIP_PATH")"
    ED_SIG_ATTR="$SIG_OUTPUT"
else
    ED_SIG_ATTR="length=\"$ZIP_SIZE\""
fi

PUB_DATE="$(LC_ALL=C date -u "+%a, %d %b %Y %H:%M:%S +0000")"
APPCAST_PATH="$OUT_DIR/appcast.xml"

cat > "$APPCAST_PATH" <<EOF
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle" xmlns:dc="http://purl.org/dc/elements/1.1/">
  <channel>
    <title>Veil Updates</title>
    <language>en</language>
    <item>
      <title>Veil ${VERSION}</title>
      <pubDate>${PUB_DATE}</pubDate>
      <sparkle:version>${BUILD_NUMBER}</sparkle:version>
      <sparkle:shortVersionString>${VERSION}</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion>
      <description><![CDATA[<p>${RELEASE_NOTES}</p>]]></description>
      <enclosure url="${DOWNLOAD_BASE_URL}/${ZIP_NAME}" ${ED_SIG_ATTR} type="application/octet-stream" />
    </item>
  </channel>
</rss>
EOF

echo "==> Release artifacts ready:"
ls -lh "$ZIP_PATH" "$DMG_PATH" "$APPCAST_PATH"
