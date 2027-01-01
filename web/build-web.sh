#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
export PATH="$HOME/Developer/flutter/bin:$PATH"
command -v flutter >/dev/null || { echo "Flutter non trovato."; exit 1; }
command -v zip >/dev/null || { echo "zip non trovato."; exit 1; }
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
flutter create --platforms=web --project-name=foxtrot --no-pub "$WORK/project"
cd "$WORK/project"
rm -rf lib test web
cp -R "$ROOT/lib" "$ROOT/test" "$ROOT/web" .
cp "$ROOT/pubspec.yaml" "$ROOT/analysis_options.yaml" .
flutter pub get
flutter analyze --no-fatal-infos lib
flutter test
flutter build web --release --no-web-resources-cdn --dart-define="FOXTROT_DONATION_EMAIL=${FOXTROT_DONATION_EMAIL:-}"
test -s build/web/main.dart.js
test -s build/web/index.html
test -s build/web/flutter_bootstrap.js
test -s build/web/media-session.js
# Web distribution contains only static app assets and runtime config.
# No source credentials and no Flutter SDK on the NAS.
OUT="${1:-$HOME/Desktop}"
mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"
NAME="Foxtrot-1.0.20-Web-NAS"
mkdir "$WORK/$NAME"
cp -R "$ROOT/deploy-template/." "$WORK/$NAME/"
cp -R build/web "$WORK/$NAME/site"
chmod +x "$WORK/$NAME/05-validate-upstream.sh"
# For this workplace use case no persistent offline app cache.
rm -f "$WORK/$NAME/site/flutter_service_worker.js"
printf '{"version":"1.0.20"}\n' > "$WORK/$NAME/site/version.json"
(cd "$WORK/$NAME/site" && zip -qr "$WORK/Foxtrot-1.0.20-Web-site.zip" . -x '.*' '*/.*')
mv "$WORK/Foxtrot-1.0.20-Web-site.zip" "$OUT/"
cp "$ROOT/README-NAS.txt" "$WORK/$NAME/"
# Include the dormant, signed updater kit; no private key or service is enabled by default.
if [[ -f "$ROOT/../release-kit/update-web.py" ]]; then
  mkdir "$WORK/$NAME/release-kit"
  for f in Dockerfile update-web.py compose.updater.yaml default.conf.updater.template 05-validate-upstream.updater.sh README.md; do
    cp "$ROOT/../release-kit/$f" "$WORK/$NAME/release-kit/"
  done
fi
(cd "$WORK" && zip -qr "$NAME.zip" "$NAME" && unzip -tq "$NAME.zip")
mv "$WORK/$NAME.zip" "$OUT/$NAME.zip"
echo "Pacchetto NAS: $OUT/$NAME.zip"
