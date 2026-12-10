#!/bin/bash
# 在云 Mac 上一键构建 Reader.ipa
#
# 用法：
#   curl --noproxy '*' -sL -o build.sh https://raw.githubusercontent.com/l700353/reader/main/build.sh
#   bash build.sh
#
# 第二次之后会自动 git pull + 增量编译，通常 30 秒出包。

set -e

REPO="${REPO:-https://github.com/l700353/reader.git}"
WORK="${WORK:-$HOME/reader}"

echo "════════════════════════════════════"
echo " Reader 构建脚本"
echo "════════════════════════════════════"

# ── 1) 代码 ─────────────────────────
echo ""
echo "==> 准备代码"
# 国内访问 GitHub 经常拉不动，拉取失败就用本地代码继续，不要中断构建
unset http_proxy https_proxy HTTP_PROXY HTTPS_PROXY all_proxy ALL_PROXY 2>/dev/null || true

if [ -d "$WORK/.git" ]; then
    cd "$WORK"
    if git -c http.version=HTTP/1.1 fetch --depth 1 origin main -q 2>/dev/null \
       && git reset --hard origin/main -q 2>/dev/null; then
        echo "已更新到 $(git rev-parse --short HEAD)"
    else
        echo "拉取失败，使用本地代码 $(git rev-parse --short HEAD 2>/dev/null || echo unknown)"
    fi
elif [ -d "$WORK/ios/Sources" ]; then
    # zip 解压出来的代码没有 .git，直接用
    cd "$WORK"
    echo "使用现有代码 $WORK"
else
    if ! git -c http.version=HTTP/1.1 clone --depth 1 "$REPO" "$WORK" 2>/dev/null; then
        echo "克隆失败：请先手动把代码放到 $WORK"
        exit 1
    fi
    cd "$WORK"
    echo "已克隆 $(git rev-parse --short HEAD)"
fi

# ── 2) xcodegen ─────────────────────
echo ""
echo "==> 检查 xcodegen"
if command -v xcodegen >/dev/null 2>&1; then
    echo "已安装: $(xcodegen --version 2>&1 | head -1)"
else
    echo "正在安装…"
    curl --noproxy '*' -sL -o /tmp/xcodegen.zip \
        https://github.com/yonaskolb/XcodeGen/releases/latest/download/xcodegen.zip
    unzip -q -o /tmp/xcodegen.zip -d /tmp/xcodegen
    mkdir -p "$HOME/bin"
    if [ -f /tmp/xcodegen/xcodegen/bin/xcodegen ]; then
        cp -f /tmp/xcodegen/xcodegen/bin/xcodegen "$HOME/bin/"
    else
        cp -f /tmp/xcodegen/bin/xcodegen "$HOME/bin/"
    fi
    chmod +x "$HOME/bin/xcodegen"
    export PATH="$HOME/bin:$PATH"
    if ! grep -q 'HOME/bin' "$HOME/.zshrc" 2>/dev/null; then
        echo 'export PATH="$HOME/bin:$PATH"' >> "$HOME/.zshrc"
    fi
    echo "已安装到 $HOME/bin/xcodegen"
fi

# ── 3) 生成工程 ─────────────────────
echo ""
echo "==> 生成 Xcode 工程"
cd "$WORK/ios"
xcodegen generate

# ── 4) 编译 ─────────────────────────
echo ""
echo "==> 编译（第一次 3-5 分钟，之后增量很快）"
set +e
xcodebuild archive \
    -project Reader.xcodeproj \
    -scheme Reader \
    -configuration Release \
    -destination 'generic/platform=iOS' \
    -archivePath build/Reader.xcarchive \
    CODE_SIGNING_ALLOWED=NO \
    CODE_SIGNING_REQUIRED=NO \
    CODE_SIGN_IDENTITY="" \
    DEVELOPMENT_TEAM="" \
    > /tmp/xcodebuild.log 2>&1
BUILD_STATUS=$?
set -e

if [ $BUILD_STATUS -ne 0 ] || grep -q "error:" /tmp/xcodebuild.log; then
    echo ""
    echo "════════ 编译失败 ════════"
    grep -E "error:" /tmp/xcodebuild.log | head -30
    echo ""
    echo "完整日志：/tmp/xcodebuild.log"
    exit 1
fi

echo "编译成功"

# ── 5) 补签名槽位 ───────────────────
echo ""
echo "==> 补签名槽位"
APP="build/Reader.xcarchive/Products/Applications/Reader.app"
if [ ! -d "$APP" ]; then
    echo "找不到 $APP"
    find build -maxdepth 4 -name "*.app" -print
    exit 1
fi
codesign --force --sign - --timestamp=none "$APP"
if otool -l "$APP/Reader" | grep -q LC_CODE_SIGNATURE; then
    echo "签名槽位已就绪"
else
    echo "签名槽位缺失"
    exit 1
fi

# ── 6) 打包 ─────────────────────────
echo ""
echo "==> 打包 IPA"
cd build
rm -rf Payload Reader.ipa
mkdir -p Payload
cp -R Reader.xcarchive/Products/Applications/Reader.app Payload/
zip -qry Reader.ipa Payload

SIZE=$(du -h Reader.ipa | cut -f1)
echo ""
echo "════════════════════════════════════"
echo " ✅ 完成"
echo "════════════════════════════════════"
echo " IPA: $WORK/ios/build/Reader.ipa  ($SIZE)"
echo ""
echo " 拿出来的办法："
echo "   · 在 VNC 里打开「访达」→ 前往文件夹，粘贴上面这个路径"
echo "   · 或者拖动文件到 VNC 客户端的文件传输里"
echo ""
