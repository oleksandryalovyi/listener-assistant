#!/usr/bin/env bash
# Збирає ListenerHelper.app у ./build і (з --run) запускає його.
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release
BIN_DIR="$(swift build -c release --show-bin-path)"

APP="build/ListenerHelper.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/ListenerHelper" "$APP/Contents/MacOS/"
cp Resources/Info.plist "$APP/Contents/Info.plist"
# Ресурсні бандли залежностей (якщо є)
find "$BIN_DIR" -maxdepth 1 -name "*.bundle" -exec cp -R {} "$APP/Contents/Resources/" \;

# Підпис. Сталий сертифікат (scripts/make-signing-cert.sh) зберігає дозволи macOS
# між збірками; ad-hoc підпис змушує давати їх заново після кожної збірки.
IDENTITY="${SIGN_IDENTITY:-}"
if [[ -z "$IDENTITY" ]] && security find-certificate -c "ListenerHelper Dev" >/dev/null 2>&1; then
    IDENTITY="ListenerHelper Dev"
fi
if [[ -n "$IDENTITY" ]]; then
    codesign --force --deep --sign "$IDENTITY" "$APP"
    echo "Підписано: $IDENTITY"
else
    codesign --force --deep --sign - "$APP"
    echo "⚠️  Ad-hoc підпис: після кожної збірки macOS вимагатиме дозволи заново."
    echo "   Один раз запусти scripts/make-signing-cert.sh, щоб це виправити."
fi

echo "Готово: $APP"
if [[ "${1:-}" == "--run" ]]; then open "$APP"; fi
