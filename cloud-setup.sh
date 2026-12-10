#!/bin/bash
# 云 Mac 一键初始化
# 用法：bash cloud-setup.sh
#
# 做的事：检查 Xcode → 装 xcodegen → 克隆仓库
# 跑完之后就能用 preview.sh（看界面）和 build.sh（出 IPA）

set -e

echo "═══════════════════════════════════════"
echo "  Reader · 云 Mac 初始化"
echo "═══════════════════════════════════════"

# ── 1) Xcode ─────────────────────────
echo ""
echo "==> 1/5 检查 Xcode"
if ! command -v xcodebuild >/dev/null 2>&1; then
    echo "❌ 找不到 xcodebuild"
    echo "   如果这台机器没装 Xcode，在 App Store 搜索 Xcode 安装（约 15 GB）"
    echo "   或者换一台带 Xcode 的机器"
    exit 1
fi
xcodebuild -version

# ── 2) 许可协议 ──────────────────────
echo ""
echo "==> 2/5 Xcode 许可与首次启动"
NEED_LAUNCH=0
xcodebuild -checkFirstLaunchStatus >/dev/null 2>&1 || NEED_LAUNCH=1
if [ "$NEED_LAUNCH" -eq 1 ]; then
    echo ""
    echo "⚠️  需要先同意许可协议并安装组件。请在终端里手动执行这两行："
    echo ""
    echo "    sudo xcodebuild -license accept"
    echo "    sudo xcodebuild -runFirstLaunch"
    echo ""
    echo "    然后重新运行本脚本：bash cloud-setup.sh"
    exit 1
fi
echo "已就绪"

# ── 3) 模拟器 ────────────────────────
echo ""
echo "==> 3/5 检查模拟器"
IPHONE_COUNT=$(xcrun simctl list devices available 2>/dev/null | grep -c "iPhone" || true)
if [ "$IPHONE_COUNT" -eq 0 ]; then
    echo "⚠️  没有可用的 iPhone 模拟器"
    echo "   打开 Xcode → Settings → Platforms → 下载一个 iOS 版本"
    echo "   （只是看界面用；直接出 IPA 可以不装模拟器）"
else
    echo "可用 iPhone 模拟器：$IPHONE_COUNT 个"
    xcrun simctl list devices available 2>/dev/null | grep "iPhone" | head -3 | sed 's/^/    /'
fi

# ── 4) xcodegen ──────────────────────
echo ""
echo "==> 4/5 安装 xcodegen"
if command -v xcodegen >/dev/null 2>&1; then
    echo "已安装：$(xcodegen --version 2>&1 | head -1)"
else
    echo "下载二进制…"
    curl --noproxy '*' -sL -o /tmp/xg.zip \
        https://github.com/yonaskolb/XcodeGen/releases/latest/download/xcodegen.zip
    unzip -q -o /tmp/xg.zip -d /tmp/xg
    mkdir -p "$HOME/bin"
    if [ -f /tmp/xg/xcodegen/bin/xcodegen ]; then
        cp -f /tmp/xg/xcodegen/bin/xcodegen "$HOME/bin/"
    else
        cp -f /tmp/xg/bin/xcodegen "$HOME/bin/"
    fi
    chmod +x "$HOME/bin/xcodegen"
    if ! grep -q 'HOME/bin' "$HOME/.zshrc" 2>/dev/null; then
        echo 'export PATH="$HOME/bin:$PATH"' >> "$HOME/.zshrc"
    fi
    export PATH="$HOME/bin:$PATH"
    echo "已安装：$(xcodegen --version 2>&1 | head -1)"
fi

# ── 5) 仓库 ──────────────────────────
echo ""
echo "==> 5/5 准备代码"
if [ -d "$HOME/reader/.git" ]; then
    cd "$HOME/reader"
    git -c http.proxy= -c https.proxy= fetch --depth 1 origin main -q 2>/dev/null || git -c http.proxy= -c https.proxy= fetch origin main -q
    git reset --hard origin/main -q
    echo "已更新到 $(git rev-parse --short HEAD)"
else
    git -c http.proxy= -c https.proxy= clone --depth 1 https://github.com/l700353/reader.git "$HOME/reader"
    cd "$HOME/reader"
    echo "已克隆 $(git rev-parse --short HEAD)"
fi

# ── 完成 ────────────────────────────
echo ""
echo "═══════════════════════════════════════"
echo " ✅ 准备完成"
echo "═══════════════════════════════════════"
echo ""
echo " 两个命令记住就够了："
echo ""
echo "   看界面（模拟器截图）"
echo "     bash ~/reader/preview.sh"
echo ""
echo "   出安装包（Reader.ipa）"
echo "     bash ~/reader/build.sh"
echo ""
echo " 截图会存到桌面：~/Desktop/reader-shot.png"
echo " IPA 会存到：~/reader/ios/build/Reader.ipa"
echo ""
