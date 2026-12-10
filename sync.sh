#!/bin/bash
# 可靠地把最新代码同步到 ~/reader
#
# 为什么需要这个脚本：
#   ghproxy / jsDelivr / gitmirror 都有缓存，甚至会返回 0 字节，
#   结果就是「代码没更新但 curl 不报错」，白编译好几轮。
#   git clone 走 git 协议，不吃 CDN 缓存，是唯一可靠的方式。
#
# 用法：bash sync.sh

set -e

REPO="https://github.com/l700353/reader.git"
WORK="$HOME/reader"
TMP="$HOME/.reader-sync"

# 这台机器的环境变量里写死了 127.0.0.1:7897，但那个代理没在跑，
# 所有走代理的请求都会失败，必须先清掉。
unset http_proxy https_proxy HTTP_PROXY HTTPS_PROXY all_proxy ALL_PROXY 2>/dev/null || true

echo "════════════════════════════════"
echo " 同步最新代码"
echo "════════════════════════════════"

rm -rf "$TMP"

echo "从 GitHub 拉取（git 协议，不吃 CDN 缓存）…"
git -c http.version=HTTP/1.1 clone --depth 1 "$REPO" "$TMP"

if [ ! -d "$TMP/ios/Sources" ]; then
    echo "拉取失败：没有拿到 ios/Sources"
    exit 1
fi

echo "拉到了 $(cd "$TMP" && git rev-parse --short HEAD)"

# 整体替换，避免旧文件残留导致「改了没生效」
rm -rf "$WORK/ios/Sources"
mkdir -p "$WORK/ios"
cp -R "$TMP/ios/Sources" "$WORK/ios/Sources"
cp -f "$TMP/ios/project.yml" "$WORK/ios/project.yml"
cp -f "$TMP/build.sh" "$WORK/build.sh" 2>/dev/null || true

# 清掉上次的构建缓存，防止「Multiple commands produce」这类残留问题
rm -rf "$WORK/ios/build"

rm -rf "$TMP"

echo ""
echo "════════════════════════════════"
echo " 已同步到 $WORK"
echo "════════════════════════════════"
echo ""
echo "文件校验（字节数）："
wc -c "$WORK"/ios/Sources/*.swift | tail -12
echo ""
echo "接下来：bash ~/reader/build.sh"
echo ""
