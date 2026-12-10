#!/bin/bash
# 在云 Mac 上跑：编译到模拟器 + 截图
# 用法：bash preview.sh [模拟器名称]
#
# 默认 iPhone 16，如果想换：
#   bash preview.sh "iPad Pro 13-inch (M4)"

set -e

DEVICE="${1:-iPhone 16}"
WORK="${WORK:-$HOME/reader}"
SHOT="${SHOT:-$HOME/Desktop/reader-shot.png}"

echo "════════════════════════════════"
echo " Reader 模拟器预览"
echo " 设备: $DEVICE"
echo "════════════════════════════════"

cd "$WORK"
if [ -d .git ]; then
    git -c http.version=HTTP/1.1 fetch --depth 1 origin main -q 2>/dev/null || true
    git -c http.proxy= -c https.proxy= reset --hard origin/main -q 2>/dev/null || true
    echo "代码已更新到 $(git rev-parse --short HEAD)"
else
    echo "使用现有代码（非 git 仓库）"
fi

cd ios

if ! command -v xcodegen >/dev/null 2>&1; then
    echo "安装 xcodegen…"
    curl --noproxy '*' -sL -o /tmp/xg.zip https://github.com/yonaskolb/XcodeGen/releases/latest/download/xcodegen.zip
    unzip -q -o /tmp/xg.zip -d /tmp/xg
    mkdir -p "$HOME/bin"
    cp -f /tmp/xg/xcodegen/bin/xcodegen "$HOME/bin/" 2>/dev/null || cp -f /tmp/xg/bin/xcodegen "$HOME/bin/"
    chmod +x "$HOME/bin/xcodegen"
    export PATH="$HOME/bin:$PATH"
fi

echo "生成工程…"
xcodegen generate >/dev/null

echo "编译（Debug，比 Release 快很多）…"
set +e
xcodebuild -project Reader.xcodeproj \
    -scheme Reader \
    -configuration Debug \
    -destination "platform=iOS Simulator,name=$DEVICE" \
    -derivedDataPath build \
    build > /tmp/build.log 2>&1
set -e

if grep -q "BUILD FAILED" /tmp/build.log; then
    echo ""
    echo "════════ 编译失败 ════════"
    grep -E "error:" /tmp/build.log | head -15
    echo ""
    if grep -q "Multiple commands produce" /tmp/build.log; then
        echo "---- 冲突详情 ----"
        grep -A6 "Multiple commands produce" /tmp/build.log | head -20
    fi
    echo ""
    echo "完整日志：/tmp/build.log"
    exit 1
fi
echo "编译成功"

APP=$(find build/Build/Products -name "Reader.app" -maxdepth 3 | head -1)
if [ -z "$APP" ]; then
    echo "找不到 Reader.app，编译失败"
    exit 1
fi
echo "产物: $APP"

echo "启动模拟器…"
xcrun simctl boot "$DEVICE" 2>/dev/null || true
open -a Simulator || true
sleep 4

echo "安装并启动…"
xcrun simctl install booted "$APP"
xcrun simctl launch booted com.reader.app || true
sleep 3

echo "截图…"
xcrun simctl io booted screenshot "$SHOT"
echo ""
echo "════════════════════════════════"
echo " 截图已保存：$SHOT"
echo "════════════════════════════════"
echo " 把这个文件发给我，我就能看图改代码。"
echo ""
