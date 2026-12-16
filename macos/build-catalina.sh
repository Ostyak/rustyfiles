#!/bin/bash
# Сборка rustyfiles для macOS 10.15 (Catalina) — порт macos/build.sh.
#
# Отличия от оригинального build.sh:
#   * Тулчейны из ~/qwen/.toolchains (переопределяется RUSTYFILES_TOOLCHAINS):
#     Swift 5.10.1 (пропатченный, см. prepare-rustyfiles-toolchain.sh) + Rust 1.100.1.
#   * MACOSX_DEPLOYMENT_TARGET=10.15 (в оригинале 26.0).
#   * Вместо `swift build` — прямой swiftc: SwiftPM на Catalina не работает
#     (swift-build требует SHA256 из CryptoKit, которого в системе нет).
#   * SDK — системный MacOSX11.1.sdk (SDK 10.15 компилятор отвергает: старые
#     Swift-оверлеи), цель компиляции — x86_64-apple-macosx10.15.
#   * В бандл вкладывается рантайм Swift-тулчейна (libswiftCore, libswift_Concurrency,
#     libswiftDarwin, libswiftSwiftOnoneSupport): системный Swift 5.1-рантайм не
#     понимает mangled names нового компилятора. Зависимости бинарника перевязываются
#     на @executable_path/../Frameworks/SwiftRuntime + rpath.
#   * LSMinimumSystemVersion в Info.plist — 10.15.
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG="${1:-release}"
TOOLCHAINS="${RUSTYFILES_TOOLCHAINS:-$HOME/qwen/.toolchains}"
SWIFT_BIN="$TOOLCHAINS/swift-5.10.1/swift-5.10.1-pkg/Payload"
RUST_BIN="$TOOLCHAINS/rust-1.100.1/bin"
SDK="/Library/Developer/CommandLineTools/SDKs/MacOSX11.1.sdk"
TARGET="x86_64-apple-macosx10.15.4"
[ -x "$SWIFT_BIN/usr/bin/swiftc" ] || { echo "Нет тулчейна Swift: $SWIFT_BIN — запусти prepare-rustyfiles-toolchain.sh" >&2; exit 1; }
export PATH="$RUST_BIN:$PATH"
export MACOSX_DEPLOYMENT_TARGET=10.15.4

SWIFT_SRC=macos/Sources
RF_MAC=(--manifest-path crates/rf-mac/Cargo.toml --target-dir target/mac)

echo "==> Rust core (rf-mac)"
cargo build "${RF_MAC[@]}" --lib --release

echo "==> Swift bindings"
# Не `cargo run`: он тянет cargo metadata по всему workspace, а там windows-capture
# с emoji-именем файла (U+1FAB2), которое эта система не может создать (EILSEQ).
# Готовый бинарник uniffi-bindgen вызывается напрямую.
UNIFFI_BIN=target/mac/release/uniffi-bindgen
[ -x "$UNIFFI_BIN" ] || cargo build "${RF_MAC[@]}" --release --bin uniffi-bindgen
# --metadata-no-deps: без него uniffi зовёт полный `cargo metadata`, а тот тянет
# windows-capture с emoji-именем (U+1FAB2), которое эта система не создаёт (EILSEQ).
"$UNIFFI_BIN" generate --metadata-no-deps \
    --library target/mac/release/librf_mac.dylib --language swift --out-dir target/mac/uniffi-swift
mkdir -p "$SWIFT_SRC/RustyFiles/Generated" "$SWIFT_SRC/rf_macFFI/include"
cp target/mac/uniffi-swift/rf_mac.swift "$SWIFT_SRC/RustyFiles/Generated/RustCore.swift"
cp target/mac/uniffi-swift/rf_macFFI.h "$SWIFT_SRC/rf_macFFI/include/rf_macFFI.h"
cp target/mac/uniffi-swift/rf_macFFI.modulemap "$SWIFT_SRC/rf_macFFI/include/module.modulemap"

echo "==> Swift app ($CONFIG) — прямой swiftc"
OPT=""
[ "$CONFIG" = "release" ] && OPT="-O"
SRCS=$(find "$SWIFT_SRC/RustyFiles" -name '*.swift' | sort)
mkdir -p macos/build
# -disable-ast-verifier: бинарники этого тулчейна собраны с assertions, поэтому
# верификатор AST (в т.ч. ClangImporter::verifyAllModules) включён и падает на
# CGEvent.event из CoreGraphics SDK 11.1 (cast<Ty> assert). В релизных тулчейнах
# верификатор и так выключен — на кодген не влияет.
# -headerpad: install_name_tool and codesign_allocate add load commands to this
# binary afterwards (rpath, runtime relinking, signature); the default pad runs
# out and codesign_allocate fails with "larger updated load commands do not fit".
"$SWIFT_BIN/usr/bin/swiftc" $OPT \
    -sdk "$SDK" -target "$TARGET" -swift-version 5 \
    -Xfrontend -disable-ast-verifier \
    -Xlinker -headerpad -Xlinker 32768 \
    -I "$SWIFT_SRC/rf_macFFI/include" \
    $SRCS \
    target/mac/release/librf_mac.a \
    -framework AppKit -framework Quartz -framework CoreWLAN -framework CoreFoundation -liconv \
    -o macos/build/RustyFiles

echo "==> Bundle"
VERSION="$(sed -n '/^\[workspace.package\]/,/^\[/s/^version = "\(.*\)"/\1/p' Cargo.toml)"
APP=macos/build/rustyfiles.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks/SwiftRuntime"
cp macos/build/RustyFiles "$APP/Contents/MacOS/RustyFiles"
sed -e "s/__VERSION__/$VERSION/g" -e "s|<string>26.0</string>|<string>10.15.4</string>|" \
    macos/Info.plist > "$APP/Contents/Info.plist"

# Рантайм Swift-тулчейна в бандл + перевязка зависимостей бинарника.
BIN="$APP/Contents/MacOS/RustyFiles"
RT_SRC="$SWIFT_BIN/usr/lib/swift/macosx"
for lib in libswiftCore.dylib libswift_Concurrency.dylib libswiftDarwin.dylib libswiftSwiftOnoneSupport.dylib; do
    cp "$RT_SRC/$lib" "$APP/Contents/Frameworks/SwiftRuntime/$lib"
    codesign --force --sign - "$APP/Contents/Frameworks/SwiftRuntime/$lib" >/dev/null 2>&1 || true
    # и абсолютные, и @rpath-ссылки бинарника на системный рантайм — на бандловые
    install_name_tool -change "/usr/lib/swift/$lib" "@executable_path/../Frameworks/SwiftRuntime/$lib" "$BIN" 2>/dev/null || true
    install_name_tool -change "@rpath/$lib" "@executable_path/../Frameworks/SwiftRuntime/$lib" "$BIN" 2>/dev/null || true
done
install_name_tool -add_rpath "@executable_path/../Frameworks" "$BIN" 2>/dev/null || true
codesign --force --sign - "$BIN" >/dev/null

# Иконка приложения (как в оригинале). На 10.15 NSImage не умеет SVG — сначала
# растеризируем логотип в PNG (svg2png.swift через qlmanage), потом make_icon.
LOGO_SVG=crates/rf-app/assets/rustyfiles.svg
LOGO_PNG=target/mac/rustyfiles.png   # svg2png сохраняет <stem>.png
ICNS=target/mac/AppIcon.icns
if [ ! -f "$ICNS" ] || [ "$LOGO_SVG" -nt "$ICNS" ] || [ macos/tools/make_icon.swift -nt "$ICNS" ] || [ macos/tools/svg2png.swift -nt "$ICNS" ]; then
    "$SWIFT_BIN/usr/bin/swift" macos/tools/svg2png.swift 1024 target/mac "$LOGO_SVG"
    "$SWIFT_BIN/usr/bin/swift" macos/tools/make_icon.swift "$LOGO_PNG" "$ICNS"
fi
cp "$ICNS" "$APP/Contents/Resources/AppIcon.icns"

# Иконки Lucide (как в оригинале).
lucide() { ls -d "${CARGO_HOME:-$HOME/.cargo}"/registry/src/*/gpui-kit-assets-0.9.0/assets/icons 2>/dev/null | head -1 || true; }
LUCIDE="$(lucide)"
if [ -z "$LUCIDE" ]; then
    echo "==> fetching gpui-kit-assets (the icons) with cargo..."
    cargo fetch --locked --manifest-path Cargo.toml --target "$(rustc -vV | sed -n 's/^host: //p')"
    LUCIDE="$(lucide)"
    [ -n "$LUCIDE" ] || { echo "gpui-kit-assets-0.9.0 is not in cargo's registry; run: cargo fetch" >&2; exit 1; }
fi
# На 10.15 NSImage не читает SVG — растеризируем иконки в PNG (96 px = 4× от 24).
mkdir -p "$APP/Contents/Resources/icons"
grep -v '^#' macos/icons.txt | while read -r name; do
    if [ -n "$name" ]; then echo "$LUCIDE/$name.svg"; fi
done > /tmp/rustyfiles-icon-list.txt
xargs "$SWIFT_BIN/usr/bin/swift" macos/tools/svg2png.swift 96 "$APP/Contents/Resources/icons" < /tmp/rustyfiles-icon-list.txt \
    || echo "предупреждение: часть иконок не растеризована" >&2
cp "$LUCIDE/../../LICENSE-LUCIDE" "$APP/Contents/Resources/icons/" 2>/dev/null || true

# Локализация и тексты ядра (как в оригинале).
python3 macos/tools/l10n.py "$SWIFT_SRC/RustyFiles" macos/Localization "$APP/Contents/Resources"
python3 macos/tools/core_texts.py . macos/Localization > "$APP/Contents/Resources/core-texts.json"

codesign --force --sign - "$APP" >/dev/null
echo "$APP"