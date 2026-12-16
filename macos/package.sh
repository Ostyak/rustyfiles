#!/bin/bash
# Упаковка rustyfiles для macOS: два установщика из одного бандла.
#   * rustyfiles-<версия>.dmg — образ с перетаскиванием в «Программы» (классика macOS);
#   * rustyfiles-<версия>.pkg — установщик с мастером, сам копирует в /Applications.
#
# Если бандла нет, сначала запускается сборка (macos/build-catalina.sh release).
# Подпись: бандл и pkg — ad-hoc (локальная установка без Developer ID). Для раздачи
# посторонним нужна подпись Developer ID и notarization (на 10.15 — вне SCOPE).
set -euo pipefail
cd "$(dirname "$0")/.."

APP=macos/build/rustyfiles.app
if [ ! -d "$APP" ]; then
    echo "==> Бандла нет, собираю..."
    bash macos/build-catalina.sh release
fi

VERSION="$(sed -n '/^\[workspace.package\]/,/^\[/s/^version = "\(.*\)"/\1/p' Cargo.toml)"
[ -n "$VERSION" ] || { echo "Не нашёл версию в Cargo.toml" >&2; exit 1; }
OUT=macos/build
DMG="$OUT/rustyfiles-$VERSION.dmg"
PKG="$OUT/rustyfiles-$VERSION.pkg"

echo "==> DMG (rustyfiles $VERSION)"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
ditto "$APP" "$STAGE/rustyfiles.app"
ln -s /Applications "$STAGE/Applications"   # ярлык «Программы» рядом с приложением
rm -f "$DMG"
hdiutil create -volname "RustyFiles $VERSION" -srcfolder "$STAGE" -ov -format UDZO "$DMG" >/dev/null
# образ проверяется монтированием (в пути монтирования есть пробелы — ищем подстроку)
MOUNT=$(hdiutil attach -nobrowse -readonly "$DMG" | grep -o '/Volumes/.*' | head -1)
if [ -n "$MOUNT" ]; then ls "$MOUNT"; hdiutil detach "$MOUNT" >/dev/null; fi

echo "==> PKG (rustyfiles $VERSION)"
rm -f "$PKG"
# старый pkgbuild (10.15): --component принимает только путь, место установки — отдельно
pkgbuild --component "$APP" \
    --install-location /Applications \
    --identifier com.rustyfiles.mac.installer \
    --version "$VERSION" \
    "$PKG" >/dev/null

echo
echo "Готово:"
echo "  $DMG  — открыть и перетащить rustyfiles в «Программы»"
echo "  $PKG  — двойной клик, или: sudo installer -pkg \"$PKG\" -target /"