# 云 Mac 终端编译 IPA · 完整操作手册

> 这份文档记录从零到装机的全部步骤，以及所有踩过的坑。
> 照着做，一条命令出包。

---

## 一、连上云 Mac

### 连接方式

用 ToDesk 连（Windows / iPad 都行），服务商会给设备码和临时密码。

连上后看到 macOS 桌面。

### 机器信息（当前这台）

| 项 | 值 |
|---|---|
| 用户名 | `chuzu` |
| 管理员密码（sudo / 解锁） | `6666` |
| 主机名 | `M2-8G-X03` |
| Xcode | 27.2 |
| 模拟器 | 6 个 iPhone（含 iPhone 18 Pro） |

### 打开终端

```
访达 → 菜单栏「前往」→「实用工具」→ 双击「终端」
```

或者有外接键盘：`Cmd + 空格` → 输入 `terminal` → 回车

---

## 二、⚠️ 第一个坑：代理

**这台机器环境变量里写死了代理，但代理没在跑。** 所有走代理的请求都会秒失败。

```bash
HTTP_PROXY=http://127.0.0.1:7897
HTTPS_PROXY=http://127.0.0.1:7897
```

### 症状

```
fatal: unable to access 'https://github.com/...': 
Failed to connect to 127.0.0.1 port 7897 after 0 ms: Couldn't connect to server
```

### 解决

**每开一个新终端窗口，先跑这句**：

```bash
unset HTTP_PROXY HTTPS_PROXY
```

### 永久解决（可选）

```bash
grep -n PROXY ~/.zshrc ~/.zprofile 2>/dev/null
```

找到那两行，用 `#` 注释掉，下次开终端就不用再 unset 了。

---

## 三、⚠️ 第二个坑：CDN 缓存

下载源码时，这些源**会缓存旧文件，甚至返回 0 字节**：

| 源 | 问题 |
|---|---|
| `hub.gitmirror.com` | 返回 **0 字节**，`curl` 不报错，文件被清空 |
| `cdn.jsdelivr.net` | 缓存 `@main` 分支 **12 小时** |
| `ghproxy.net` | 同样有缓存层 |

**后果**：你以为更新了代码，实际在用旧文件，编译报错或行为不变，白折腾好几轮。

### 唯一可靠的同步方式：git 协议

```bash
cd ~ && rm -rf reader && unset HTTP_PROXY HTTPS_PROXY && \
git clone --depth 1 https://github.com/l700353/reader.git ~/reader
```

`--depth 1` 只拉最新一次提交，34 个对象，几秒钟。

---

## 四、首次准备（只做一次）

```bash
unset HTTP_PROXY HTTPS_PROXY
curl -sL -o /tmp/setup.sh "https://raw.githubusercontent.com/l700353/reader/main/cloud-setup.sh"
bash /tmp/setup.sh
```

它会：

```
① 检查 Xcode 版本
② 检查许可协议（没同意会告诉你怎么做）
③ 检查模拟器
④ 安装 xcodegen 到 ~/bin（不需要 sudo）
⑤ 克隆仓库到 ~/reader
```

**如果提示需要同意协议**（要输密码，密码 `6666`）：

```bash
sudo xcodebuild -license accept
sudo xcodebuild -runFirstLaunch
```

然后重新跑一次 setup。

---

## 五、日常循环（改完代码后）

### 1. 同步最新代码

```bash
unset HTTP_PROXY HTTPS_PROXY && cd ~ && rm -rf reader && \
git clone --depth 1 https://github.com/l700353/reader.git ~/reader && \
wc -c ~/reader/ios/Sources/*.swift | tail -12
```

**最后那条 `wc -c` 很重要** —— 用来核对文件字节数，确认拿到的是新版而不是缓存。

参考值：

| 文件 | 字节 |
|---|---|
| `NativeReaderView.swift` | 16189 |
| `BookStore.swift` | 14198 |
| `Models.swift` | 7765 |
| `ShelfView.swift` | 约 11000 |

### 2. 看界面（快，1-2 分钟）

```bash
bash ~/reader/preview.sh "iPhone 18 Pro"
```

做的事：

```
① 编译 Debug 版（比 Release 快一倍）
② 装进模拟器
③ 启动 App
④ 截图存到 ~/Desktop/reader-shot.png
```

**注意**：模拟器名字必须带引号，且要是这台机器上存在的型号。先查有哪些：

```bash
xcrun simctl list devices available | grep iPhone
```

### 3. 出安装包（3-5 分钟）

```bash
bash ~/reader/build.sh
```

成功输出：

```
════════════════════════════════════
 ✅ 完成
════════════════════════════════════
 IPA: /Users/chuzu/reader/ios/build/Reader.ipa  (212K)
```

---

## 六、把 IPA 拿到手

### 1. 打开所在文件夹

```bash
open ~/reader/ios/build
```

Finder 窗口会弹出来。

### 2. 顺便复制到桌面

```bash
cp ~/reader/ios/build/Reader.ipa ~/Desktop/
```

### 3. ToDesk 传出来

```
ToDesk 会话窗口
  → 工具栏找「文件」/「文件传输」图标
  → 左边 Windows，右边 Mac
  → Mac 侧打开桌面，找到 Reader.ipa
  → 拖到 Windows 侧
```

### 4. 传到 iPad

```
Windows 微信 → 文件传输助手 → 发送 Reader.ipa
iPad 微信 → 点开 → 右上角「…」→ 存储到「文件」
```

### 5. LCSign 签名安装

```
LCSign → 导入 Reader.ipa
      → 选证书：iPhone Distribution: James Edwards (6485VSR3X7)
      → Bundle ID: com.reader.app
      → 安装
```

---

## 七、编译报错怎么办

### 看完整错误

`preview.sh` 和 `build.sh` 都会把完整日志存到 `/tmp/xcodebuild.log`。

```bash
grep -E "error:" /tmp/xcodebuild.log | head -20
```

### 常见错误对照

| 错误 | 原因 | 解决 |
|---|---|---|
| `Multiple commands produce` | 两个步骤产出同一个文件 | 检查 `project.yml` 的 `sources` 是否有重复路径 |
| `Supported platforms ... is empty` | 缺 `SUPPORTED_PLATFORMS` | `project.yml` 里加 `SUPPORTED_PLATFORMS: "iphoneos iphonesimulator"` |
| 输出路径是 `.app`（没有产品名） | `PRODUCT_NAME` 为空 | `project.yml` 加 `PRODUCT_NAME: Reader` |
| `cannot find 'xxx' in scope` | 代码被误删或文件是旧版 | **先 `wc -c` 核对文件大小** |
| `Unable to find application named 'Simulator'` | 模拟器 GUI 没起 | 不影响，`simctl` 直接操作模拟器进程 |

### 清缓存重试

```bash
rm -rf ~/reader/ios/build
bash ~/reader/build.sh
```

---

## 八、当前代码状态备忘

### 已知修过的坑

| 问题 | 修法 |
|---|---|
| 未签名 binary 缺 `LC_CODE_SIGNATURE`，LCSign 装不上 | `build.sh` 里 `codesign --force --sign -` 补槽位 |
| 数据库从没打开，导入"成功"但书架空 | `BookStore.init` 里自动 `open()`，各入口兜底 |
| SwiftUI `fileImporter` 不回调，点了没反应 | 换 UIKit `UIDocumentPickerViewController` + `asCopy: true` |
| iCloud 文件读不到 | `asCopy: true` 让系统复制到本地 |
| 顶栏跑到屏幕中间、正文只占半屏 | `ZStack` 换 `overlay` 链 |
| 正文颜色发虚 | `TabView(.page)` 过渡加透明度 → 换 `ScrollView + scrollTargetBehavior(.paging)` |
| 23 MB TXT 卡死 | 导入放 `Task.detached` + 三步进度提示 |

### 还没做的

- 图标（`Resources/Assets.xcassets` 目前没被 `project.yml` 引用）
- 仿真翻页动画（现在是滑动）
- 书签
- 朗读

---

## 九、成本

| 用途 | 时间 | 费用 |
|---|---|---|
| 调一轮 UI | 3 分钟 | 约 $0.05 |
| 出一次 IPA | 5 分钟 | 约 $0.08 |
| 集中调一天 | 3 小时 | 约 $3 |

---

## 十、一条命令速查

```bash
# 同步代码
unset HTTP_PROXY HTTPS_PROXY && cd ~ && rm -rf reader && git clone --depth 1 https://github.com/l700353/reader.git ~/reader

# 看界面
bash ~/reader/preview.sh "iPhone 18 Pro"

# 出 IPA
bash ~/reader/build.sh

# 找 IPA
open ~/reader/ios/build
```
