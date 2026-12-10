# 云 Mac 上怎么用

租一台云 Mac，把下面几条命令粘进去就行。总共三步。

---

## 一、租哪家

| 服务 | 价格 | 特点 |
|---|---|---|
| **MacinCloud** | $1/小时 起 | 按小时计费，给开发者用的，Xcode 通常已装好 |
| **Scaleway** | €0.11/小时（24 小时起租） | 最便宜，网页版 VNC，但起租 24 小时 |

**推荐 MacinCloud 的 Pay-As-You-Go** —— 用几小时付几小时。

连上去的方式它会在开通后告诉你，一般是 VNC 地址 + 账号密码。iPad 上装 **RealVNC Viewer**（免费）。

---

## 二、三条命令

连上 Mac、打开**终端**（Terminal），依次粘贴：

### ① 初始化（第一次才需要）

```bash
curl -sL -o /tmp/cloud-setup.sh https://raw.githubusercontent.com/l700353/reader/main/cloud-setup.sh
bash /tmp/cloud-setup.sh
```

它会：检查 Xcode → 装 xcodegen → 克隆仓库。

**如果提示需要同意许可协议**，按它说的手动跑两行（要输入密码），然后再跑一次这个脚本。

### ② 看界面

```bash
bash ~/reader/preview.sh
```

它会：编译 Debug 版 → 装进模拟器 → 启动 → **截图存到桌面**。

跑完桌面有 `reader-shot.png`，把这个文件发给我，我就能看图改代码。

### ③ 出安装包

```bash
bash ~/reader/build.sh
```

跑完在 `~/reader/ios/build/Reader.ipa`。

---

## 三、日常循环

改完代码后（我推 GitHub），你只需要：

```bash
bash ~/reader/preview.sh     # 看效果，30 秒
```

满意后出包：

```bash
bash ~/reader/build.sh       # 出 IPA，1 分钟
```

两个脚本都会先 `git pull`，自动拿最新代码。

---

## 常见问题

**Q：提示 `xcodebuild: error: tool 'xcodebuild' requires Xcode`**

只装了 Command Line Tools，没装 Xcode。在 App Store 装 Xcode（约 15 GB）。

**Q：模拟器没有可用设备**

Xcode → Settings → Platforms → 下载一个 iOS Simulator。

只是出 IPA 的话不需要模拟器。

**Q：`preview.sh` 卡在 "启动模拟器"**

第一次启动模拟器要 1–2 分钟，正常。

**Q：截图是黑屏**

模拟器还在启动。等 5 秒再跑一次，或者手动 `xcrun simctl io booted screenshot ~/Desktop/shot.png`。

**Q：怎么把截图/IPA 拷出来**

- VNC 客户端的文件传输（Jump Desktop / RealVNC 都支持）
- 或者 `open ~/Desktop` 打开访达，拖进 iCloud Drive

---

## 成本参考

| 用途 | 时间 | 费用 |
|---|---|---|
| 跑通一次构建 | 10 分钟 | $0.17 |
| 调一轮 UI | 3 分钟 | $0.05 |
| 晚上集中调试 | 3 小时 | $3 |

**比 Codemagic 免费层排队省下来的时间，这个钱值得。**
