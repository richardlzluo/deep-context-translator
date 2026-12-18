#!/bin/zsh
# Builds a Release copy of the app and wraps it in a drag-to-Applications DMG.
#
#   scripts/package.sh            → build/Package/DeepContextTranslator-<version>.dmg and .zip
#
# The .zip is what the app's updater installs (scripts/release.sh attaches both to a GitHub release).
#
# Personal-use build: signed with your Apple Development certificate (from
# Config/Local.xcconfig), not Developer ID, and not notarized. It runs on this Mac;
# other Macs will refuse it until it's signed with Developer ID and notarized (SPEC §2).
set -euo pipefail

cd "$(dirname "$0")/.."
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer

APP_NAME=DeepContextTranslator
OUT=build/Package
ARCHIVE=$OUT/$APP_NAME.xcarchive

rm -rf "$OUT"
mkdir -p "$OUT"

echo "==> Generating the Xcode project"
xcodegen --quiet

echo "==> Building Release archive"
xcodebuild -project $APP_NAME.xcodeproj -scheme $APP_NAME -configuration Release \
  -destination "generic/platform=macOS" \
  -derivedDataPath build/DerivedData -archivePath "$ARCHIVE" -allowProvisioningUpdates \
  -quiet archive

APP="$ARCHIVE/Products/Applications/$APP_NAME.app"
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$APP/Contents/Info.plist")
BUILD=$(/usr/libexec/PlistBuddy -c "Print CFBundleVersion" "$APP/Contents/Info.plist")

echo "==> Checking the signature"
codesign --verify --deep --strict "$APP"
codesign -dvv "$APP" 2>&1 | grep -E "^(Authority=Apple|TeamIdentifier|Runtime)"
lipo -archs "$APP/Contents/MacOS/$APP_NAME"

echo "==> Making the DMG"
STAGING=$OUT/dmg
mkdir -p "$STAGING"
ditto "$APP" "$STAGING/$APP_NAME.app"
ln -s /Applications "$STAGING/Applications"
DMG=$OUT/$APP_NAME-$VERSION.dmg
hdiutil create -quiet -volname "Deep Context Translator $VERSION" -srcfolder "$STAGING" \
  -fs HFS+ -format UDZO -ov "$DMG"
rm -rf "$STAGING"

echo "==> Making the zip (for the in-app updater)"
ZIP=$OUT/$APP_NAME-$VERSION.zip
ditto -c -k --keepParent "$APP" "$ZIP"

echo "==> Done: $DMG and $ZIP (version $VERSION, build $BUILD)"
