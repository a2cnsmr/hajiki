#!/bin/zsh
# hassha にコマンドとして登録して実行する。結果は spike/build/permission.txt に出す。
# 実行したら20秒以内に hassha を終了すると、終了した後の動作も確かめられる
cd "${0:A:h}/../build"
{
  date '+[%F %T]'
  ./permission-probe "1 直接"
  ./permission-probe "2 切り離し" --disclaim
  sleep 20
  ./permission-probe "3 20秒後"
  echo 完了
} > permission.txt 2>&1
