#!/bin/zsh
# hajiki にコマンドとして登録して実行する（アクセシビリティの許可が要るため）。
# 先に swift build --package-path spike/layout でビルドしておく。結果は spike/build/layout.txt に出る
cd "${0:A:h}"
mkdir -p ../build
.build/debug/LayoutSpike > ../build/layout.txt 2>&1
