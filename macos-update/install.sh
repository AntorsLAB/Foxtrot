#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
TARGET="${1:-$HOME/Developer/foxtrot}"
export PATH="$HOME/Developer/flutter/bin:$PATH"
command -v flutter >/dev/null || { echo "Flutter non trovato."; exit 1; }
BACKUP="$(python3 "$ROOT/apply.py" "$TARGET")"
echo "Backup: $BACKUP"
cd "$TARGET"
if ! flutter pub get || ! flutter analyze --no-fatal-infos lib; then
  echo "Analisi non riuscita: ripristino automatico della versione precedente."
  cp "$BACKUP/main.dart" lib/main.dart
  cp "$BACKUP/pubspec.yaml" pubspec.yaml
  cp "$BACKUP/MainFlutterWindow.swift" macos/Runner/MainFlutterWindow.swift
  for name in DebugProfile.entitlements Release.entitlements; do cp "$BACKUP/$name" "macos/Runner/$name"; done
  for name in downloads_io.dart downloads_stub.dart; do
    if [ -f "$BACKUP/$name" ]; then cp "$BACKUP/$name" "lib/$name"; else rm -f "lib/$name"; fi
  done
  if [ -f "$BACKUP/pubspec.lock" ]; then cp "$BACKUP/pubspec.lock" pubspec.lock; else rm -f pubspec.lock; fi
  echo "Invia l'output dell'analisi. La versione precedente è stata ripristinata."
  exit 1
fi
echo "Aggiornamento applicato. Avvia: flutter run -d macos"
