#!/bin/bash
# Build on the user's own Mac; preserve existing identity, entitlements and signature.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
TARGET="${1:-$HOME/Developer/foxtrot}"
OUT="${2:-$HOME/Desktop}"
export PATH="$HOME/Developer/flutter/bin:$PATH"
[[ "$(uname -s)" == Darwin ]] || { echo "Esegui questo script sul Mac."; exit 1; }
command -v flutter >/dev/null || { echo "Flutter non trovato."; exit 1; }
command -v xcodebuild >/dev/null || { echo "Xcode non trovato."; exit 1; }
TARGET="$(cd "$TARGET" && pwd)"
cd "$TARGET"
grep -Eq '^version: *1\.0\.19\+33 *$' pubspec.yaml || { echo "Installa prima la 1.0.19."; exit 1; }
cmp -s "$ROOT/main.dart" lib/main.dart || { echo "Sorgente non corrispondente alla patch 1.0.19."; exit 1; }
for name in downloads_io.dart downloads_stub.dart; do cmp -s "$ROOT/$name" "lib/$name" || { echo "Modulo $name non corrispondente."; exit 1; }; done
[[ ! -e lib/waveform.dart ]] || { echo "Modulo forma d’onda ancora presente: applica prima la patch."; exit 1; }
OUT="$(cd "$OUT" && pwd)"
DMG="$OUT/Foxtrot-1.0.19-macOS.dmg"
[[ ! -e "$DMG" ]] || { echo "DMG già presente, spostalo prima di ricompilare: $DMG"; exit 1; }
flutter pub get
flutter analyze --no-fatal-infos lib
flutter build macos --release --dart-define="FOXTROT_RELEASE_REPO=${FOXTROT_RELEASE_REPO:-AntorsLAB/Foxtrot}" --dart-define="FOXTROT_DONATION_EMAIL=${FOXTROT_DONATION_EMAIL:-}"
PRODUCTS="$TARGET/build/macos/Build/Products/Release"
APP="$PRODUCTS/foxtrot.app"
[[ -d "$APP" ]] || APP="$PRODUCTS/Foxtrot.app"
[[ -d "$APP" ]] || { echo "Bundle Foxtrot non trovato."; exit 1; }
INFO="$APP/Contents/Info.plist"
EXEC=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$INFO")
ID=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$INFO")
VER=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$INFO")
BUILD=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$INFO")
[[ "$BUILD" == "33" ]] || { echo "Build inattesa: $BUILD"; exit 1; }
[[ "$VER" == "1.0.19" ]] || { echo "Versione inattesa: $VER"; exit 1; }
[[ "$ID" == "com.antorslab.foxtrot" ]] || { echo "Identità bundle inattesa: $ID (non modifico il Portachiavi)."; exit 1; }
echo "Architetture: $(lipo -archs "$APP/Contents/MacOS/$EXEC")"
if [[ "$(uname -m)" == arm64 ]]; then
  lipo -verify_arch arm64 "$APP/Contents/MacOS/$EXEC" || { echo "Build ARM64 non presente."; exit 1; }
fi
codesign --verify --deep --strict "$APP"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
mkdir "$WORK/payload"
ditto "$APP" "$WORK/payload/Foxtrot.app"
codesign --verify --deep --strict "$WORK/payload/Foxtrot.app"
ln -s /Applications "$WORK/payload/Applicazioni"
hdiutil create -volname "Foxtrot 1.0.19" -srcfolder "$WORK/payload" -format UDZO -ov "$WORK/Foxtrot.dmg"
hdiutil verify "$WORK/Foxtrot.dmg"
mv -n "$WORK/Foxtrot.dmg" "$DMG"
[[ ! -e "$WORK/Foxtrot.dmg" ]] || { echo "DMG di destinazione già esistente; nessun file sovrascritto."; exit 1; }
echo "Bundle Release: $APP"
echo "DMG verificato: $DMG"
echo "Apri il DMG, trascina Foxtrot in Applicazioni e avvialo dal Finder."
echo "Build locale: non notarizzata per la distribuzione pubblica."
