# 把阅读器打包成 IPA

## 一句话原理

网页本身**不能**变成 IPA。必须给它套一个原生壳（一个只有几百行 Swift 的 WKWebView App），再用 Xcode 编译 + 签名。
Xcode 只能在 macOS 上跑 —— 但可以在 **GitHub 的免费 macOS 服务器**上跑，你不需要有 Mac。

```
reader/index.html
      │
      ├─→ ios/Sources/ReaderApp.swift   （原生壳，加载网页）
      ├─→ ios/project.yml               （xcodegen 生成 Xcode 工程）
      └─→ .github/workflows/build-ipa.yml（云端 macOS 编译出 IPA）
```

## 目录结构

```
.
├── reader/index.html                      ← 网页本体（改这个）
├── ios/
│   ├── project.yml                        ← Xcode 工程描述（不用手写 .pbxproj）
│   ├── Sources/ReaderApp.swift            ← 原生壳
│   └── Resources/web/                     ← 打包时自动放入 index.html
└── .github/workflows/build-ipa.yml        ← 云端构建流水线
```

## 操作步骤（全程 iPad / 手机浏览器即可）

1. 在 GitHub 建一个仓库（Public 或 Private 都行）
2. 把这三个目录原样上传：`reader/`、`ios/`、`.github/`
3. 打开仓库的 **Actions** 标签 → 左侧选 **Build IPA** → 右侧 **Run workflow**
4. 等 3–6 分钟。成功后点进这次运行，页面底部 **Artifacts** → 下载 `Reader-ipa`
5. 解压得到 `Reader.ipa`
6. **这个 IPA 是未签名的，装不上，必须签名** —— 见下一节

每次改了 `reader/index.html` 再 push，Actions 会自动重跑出一个新 IPA。

## 签名与安装（三种路，按你的证书情况选）

### 路线 A：你手上是 p12 + mobileprovision（个人/企业证书）

用 iPhone 或 iPad 上的签名工具（ESign、GBox、爱思助手等）：

1. 在签名工具里导入你的 `.p12` 和 `.mobileprovision`，填上 p12 密码
2. 选「导入 IPA」→ 选 `Reader.ipa`
3. 点签名 → 安装
4. 装完第一次打开会提示「不受信任的开发者」→ 去 **设置 → 通用 → VPN与设备管理** 里信任

### 路线 B：你在用在线签名平台（共享证书 / 超级签）

1. 把 `Reader.ipa` 上传到平台
2. 平台用它的企业证书签完给你一个安装链接
3. 用 Safari 打开链接安装

> 注意：这类证书随时可能被吊销，一吊销你手机上所有用它的 App 同时打不开。

### 路线 C：免费 Apple ID（不需要任何证书）

用 **AltStore** 或 **SideStore**，用自己的 Apple ID 签：
- 有效期 **7 天**，到期要重签
- 不需要付费开发者账号
- AltStore 第一次需要一个电脑或另一台设备配合，SideStore 可以纯设备端

## 关于 Bundle ID

`ios/project.yml` 里写的是：

```yaml
PRODUCT_BUNDLE_IDENTIFIER: com.reader.app
```

**改成你自己的**，比如 `com.你的名字.reader`。bundle id 必须和你证书的 provision profile 匹配，否则签名会失败。

## 改网页之后怎么更新

两种做法，看你怕不怕麻烦：

| 做法 | 怎么改 | 代价 |
|---|---|---|
| **内置模式**（默认，`useRemote = false`） | 改 `reader/index.html` → push → 重新下载 IPA → 重新签名 → 重新安装 | 每次改动都要走一遍签名 |
| **远程模式** | 把网页托管到 GitHub Pages，`ReaderApp.swift` 里把 `useRemote` 改成 `true` 并填上你的地址 → 之后改网页只需 push，打开 App 自动是新版 | 需要联网；数据挂在该域名下 |

远程模式下断网会自动回退到 App 内置的那一版，不会白屏。

## 想改 App 名字 / 图标

- **名字**：`ios/project.yml` 里的 `INFOPLIST_KEY_CFBundleDisplayName: 阅读`
- **图标**：放一张 1024×1024 的 PNG，在 `project.yml` 的 target 里加 `assetCatalogs`，或者直接加 AppIcon 资源目录后重新生成

## 已知限制

- 这是 WKWebView 壳，**不是原生 App**。翻页流畅度、内存表现不如原生，但对阅读器够用。
- 每次冷启动都要重新加载网页，首帧比原生慢一点。
- 存储（IndexedDB）在 App 容器里，卸载 App 数据一起没。**原 TXT 文件留一份**。
