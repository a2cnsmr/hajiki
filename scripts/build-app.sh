#!/bin/zsh
# 開発版の「hassha dev.app」を build/ に作る。保存先とショートカットは配布版と分ける。
# 署名は仮のもの。アクセシビリティの許可を使う機能を作る時に、utusi と同じ開発用の証明書に変える
set -euo pipefail
cd "${0:A:h}/.."
CONFIG=${1:-release}
APP="build/hassha dev.app"
swift build -c "$CONFIG" --product Hassha
BIN="$(swift build -c "$CONFIG" --show-bin-path)/Hassha"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$BIN" "$APP/Contents/MacOS/Hassha"
cp Resources/Info.plist "$APP/Contents/Info.plist"
plutil -replace CFBundleIdentifier -string local.hassha.dev "$APP/Contents/Info.plist"
plutil -replace CFBundleName -string "hassha dev" "$APP/Contents/Info.plist"
plutil -replace CFBundleDisplayName -string "hassha dev" "$APP/Contents/Info.plist"
codesign --force --options runtime --sign - "$APP"
codesign --verify --strict "$APP"
echo "built: $PWD/$APP"
