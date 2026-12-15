# CloudOTP — 支持 iCloud 同步与端到端加密备份的 iOS 2FA 验证器

**简体中文** | [English](README_EN.md)

**CloudOTP** 是一款基于原生 **SwiftUI + SwiftData + CloudKit + CryptoKit** 构建的 iOS / iPadOS 双因素认证 (2FA) 应用，支持中英双语切换，兼顾多设备实时同步与离线加密容灾备份。

---

## 核心特性

1. **TOTP / HOTP 标准动态验证码引擎**
   - 完整实现 **RFC 6238 (TOTP)** 与 **RFC 4226 (HOTP)**，支持 `SHA1`、`SHA256`、`SHA512` 哈希算法、6/7/8 位验证码及自定义刷新周期（15s / 30s / 60s）。
   - 动态圆环倒计时动画，剩余不足 7 秒时自动显示**下一周期预览码**；点击一键复制并在 **30 秒后自动清除系统剪贴板**。
   - 自适应 **iPhone 单列卡片流** 与 **iPad 双列网格** 布局，内置 20+ 常见服务商配色与图标智能匹配、分组筛选、收藏置顶与搜索。

2. **CloudKit 实时同步 + iCloud 云盘加密备份双引擎**
   - **CloudKit 自动同步**：通过 SwiftData + CloudKit 私有数据库在登录同一 Apple ID 的 iPhone 与 iPad 间实时增量同步，支持离线自动回退与并发去重。
   - **iCloud Drive 加密快照 (`.cloudotp`)**：支持手动一键备份及**账号变更时自动轮转备份**（保留最近 10 份自动快照），基于 `PBKDF2-HMAC-SHA256 (120,000 次迭代) + AES-256-GCM` 认证加密。

3. **生物识别锁与零知识主密码端到端加密 (E2EE)**
   - 支持 **Face ID / Touch ID / 系统密码应用锁** 与自定义后台锁定超时时间。
   - 支持后台多任务切换器**防窥毛玻璃遮罩**及**默认隐藏验证码 (`••• •••`)** 防肩窥模式。
   - 可选开启**主密码零知识端到端加密**：所有同步至 CloudKit 的密钥均使用主密码派生密钥独立加密，云端零明文。

4. **全场景扫码与多格式批量迁移**
   - **真机相机实时扫码** + **相册截图二维码识别**（CoreImage + Vision 双引擎）+ **剪贴板 / URL Scheme (`otpauth://`) 唤起导入**。
   - 完整兼容 **Google Authenticator 批量转移二维码 (`otpauth-migration://` Protobuf 双向编解码)**、**2FAS (`.2fas` 明文与加密备份)**、**标准 `otpauth://` 文本列表** 及 **`.cloudotp` 加密备份**。
   - **完整中英双语本地化 (`zh-Hans` / `en`)**：自动跟随 iOS 系统语言，亦可在“安全与设置 -> 界面语言”中无需重启实时切换中英文。

---

## 项目目录结构

```text
CloudOTP/
├── CloudOTP.xcodeproj                 # Xcode 工程（含 CloudOTP 与 CloudOTPTests）
├── CloudOTP/
│   ├── App/                           # 应用入口、TabView 导航与 URL / 文件唤起处理
│   ├── Crypto/                        # Base32、RFC 6238/4226 生成器、AES-GCM 保险箱与主密码管理
│   ├── Models/                        # CloudKit 兼容的 SwiftData @Model 与传输 Payload
│   ├── Services/                      # CloudKit 同步、iCloud Drive 备份、URI/Protobuf/2FAS 编解码、应用锁
│   ├── Views/                         # SwiftUI 界面（组件、账号看板、相机扫码、iCloud 备份中心、安全设置）
│   ├── Utilities/                     # 品牌图标配色库、二维码生成与检测、过期剪贴板工具
│   ├── Resources/Assets.xcassets      # 应用图标与全局主题色
│   ├── Info.plist                     # 相机/FaceID 权限、URL Scheme 与 .cloudotp UTType 声明
│   └── CloudOTP.entitlements          # CloudKit 与 iCloud Documents 容器权限配置
└── CloudOTPTests/
    └── CloudOTPTests.swift            # RFC 标准测试向量、加密备份与多格式迁移单元测试
```

---

## 在 Xcode 中运行与配置真机 iCloud 指南

1. 双击打开桌面上的 `CloudOTP/CloudOTP.xcodeproj`。
2. **模拟器直接运行**：选择任意 iPhone / iPad 模拟器，按 `⌘R` 即可直接运行（未配置开发者账号或模拟器未登录 Apple ID 时，应用会自动无缝运行于本地数据库 + 文件加密备份模式）。
3. **真机开启 CloudKit 与 iCloud Drive 同步**：
   - 在 Xcode 左侧选中 `CloudOTP` 工程 -> `Targets -> CloudOTP -> Signing & Capabilities`。
   - 将 **Team** 选择为你的 Apple Developer 账号，并将 **Bundle Identifier** 修改为你自己的唯一标识（例如 `com.yourname.cloudotp`）。
   - 确认 `iCloud` Capability 下已勾选 **CloudKit** 与 **iCloud Documents**，并勾选容器 `iCloud.<你的BundleID>`。
4. **运行单元测试**：按 `⌘U` 或执行以下命令验证全部核心算法与加密逻辑：
   ```bash
   xcodebuild test -project ~/Desktop/CloudOTP/CloudOTP.xcodeproj -scheme CloudOTP -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
   ```
