#!/bin/zsh
# 試作をビルドして実行する。結果は spike/build/ に出す
set -eu
cd "${0:A:h}"
swift build
BIN="$(swift build --show-bin-path)"
mkdir -p build
"$BIN/LibrarySpike" > build/library.txt & library=$!

APP=build/CommandSpike.app
rm -rf "$APP" build/command.txt
mkdir -p "$APP/Contents/MacOS"
cp "$BIN/CommandSpike" "$APP/Contents/MacOS/"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.hassha.spike</string>
<key>CFBundleExecutable</key><string>CommandSpike</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSUIElement</key><true/>
</dict></plist>
PLIST
codesign --force --sign - "$APP"
# open は自分の環境変数をアプリに渡すので、PATH を渡さずに開く
env -i HOME="$HOME" USER="$USER" /usr/bin/open -W -n "$APP" --args "$PWD/build/command.txt"
{
  echo; echo "[アプリの終了後]"
  echo "残った sleep: $(pgrep -fx 'sleep 63.117' | wc -l | tr -d ' ')"
  echo; echo "[同じショートカットを2つのプロセスで登録]"
  "$BIN/CommandSpike" hotkey & first=$!
  sleep 1
  "$BIN/CommandSpike" hotkey
  wait $first
} >> build/command.txt
# この試作が起動したものだけを止める（秒数が目印）
for t in 61.117 62.117 63.117 64.117; do pkill -fx "sleep $t" || true; done
wait $library
cat build/library.txt build/command.txt
