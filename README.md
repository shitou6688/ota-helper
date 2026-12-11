# OTA 监管助手 — iOS 14+ 原生 IPA

通过 TrollStore（巨魔）安装，在设备上直接修改监管 / OTA 配置。

---

## ⚠️ 先读这一段

这个东西能不能在你的 iOS 14 设备上真正生效，**取决于一个硬性条件**：

> `/var/containers/Shared/SystemGroup/systemgroup.com.apple.configurationprofiles/`
> 这个目录，你装进去的 App 到底有没有写权限。

Cowabunga 在 iOS 15+ 能改，靠的是 **MacDirtyCow (CVE-2022-46689)** 内核漏洞绕过权限。
**iOS 14 没有这个漏洞**，所以只能走「TrollStore 自带的权限提升」这条路。

TrollStore 安装的 App 拥有：
- `platform-application = true`
- 无沙盒（no-sandbox）

**这通常足以写 `/var/mobile/` 下的用户偏好文件**（purplebuddy、MobileAsset），
但**不一定足够写** `SystemGroup` 容器里的 `CloudConfigurationDetails.plist`。

所以这个 App 内置了 **诊断功能**，装上后第一步先点「诊断目录权限」，
它会明确告诉你：
- 目录存不存在
- 可不可写
- 文件所有者 / 权限位
- 结论：直接写能不能成

**诊断结果决定你接下来走哪条路。**

---

## 工程结构

```
ipa_project/
├── Sources/
│   ├── main.swift          # SwiftUI 入口
│   ├── ContentView.swift   # 界面
│   └── OTAConfig.swift     # 核心逻辑（写入 + 校验 + 诊断）
├── Info.plist              # MinimumOSVersion = 14.0
├── entitlements.plist      # platform-application + no-sandbox
├── project.yml             # XcodeGen 配置
└── .github/workflows/
    └── build.yml           # GitHub Actions 自动编译
```

---

## 编译方式 A：GitHub Actions（推荐，不需要 Mac）

1. 新建一个 GitHub 仓库（可以是 private）
2. 把 `ipa_project/` 里的所有文件推到仓库根目录
3. 进入 **Actions** 标签 → 选 `Build IPA` → 点 **Run workflow**
4. 等约 5-8 分钟，在 Artifacts 里下载 `OTAHelper-IPA`
5. 解压得到 `OTAHelper.ipa`

这是 **Cowabunga Lite 官方自己用的方式**，全程白嫖 GitHub 的 macOS runner。

---

## 编译方式 B：本地 Mac

```bash
cd ipa_project
brew install xcodegen
xcodegen generate

xcodebuild \
  -project OTAHelper.xcodeproj \
  -scheme OTAHelper \
  -configuration Release \
  -sdk iphoneos \
  CODE_SIGN_IDENTITY="" \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGNING_ALLOWED=NO \
  ARCHS=arm64 \
  IPHONEOS_DEPLOYMENT_TARGET=14.0 \
  build

mkdir -p Payload
cp -R build/Release-iphoneos/OTAHelper.app Payload/
zip -r OTAHelper.ipa Payload
```

---

## 安装到设备

1. 把 `OTAHelper.ipa` 传到手机（AirDrop / 文件 App / 网页下载都行）
2. 用 **TrollStore** 打开这个 IPA → Install
3. 首次启动后，**先点「诊断目录权限」**

---

## 使用流程

### 第一步：诊断
点「诊断目录权限」，看输出。

**情况 1：监管目录可写 = true**
→ 直接进行第二步

**情况 2：监管目录不可写**
→ 这个 App 改不了监管配置。
   OTA 通道值、purplebuddy 大概率还能写（`/var/mobile/Library/Preferences/` 通常可写）。
   这种情况下你只能用**电脑端备份恢复方案**（就是我们之前做的 Python 工具）。

### 第二步：操作
| 按钮 | 作用 | 写入位置 |
|------|------|---------|
| 开启监管 | `IsSupervised=true` | CloudConfigurationDetails.plist |
| 抹除监管 | `IsSupervised=false` | 同上 |
| 写入通道值 | OTA 更新通道 | com.apple.MobileAsset.plist |

### 第三步：重启
写完**必须重启**才生效。TrollStore 环境下可以用：
- 设备关机再开机
- 或用 TrollStore 自带的 `ldid` respring 工具

---

## iOS 14 专用适配

代码里做了版本分支：

```swift
static func skipList() -> [String] {
    iosMajor <= 14 ? skipIOS14 : skipFull
}
```

| 版本 | SkipSetup 项数 | 说明 |
|------|---------------|------|
| iOS ≤ 14 | **37 项** | 去掉了 `ActionButton`、`Safety`、`TermsOfAddress`、`TapToSetup`、`IntendedUser` 这些新系统才有的键 |
| iOS 15+ | 42 项 | 完整列表 |

这样避免 iOS 14 的 Setup Assistant 遇到未知键产生异常行为。

---

## 安全性设计

1. **写前检查目录权限** —— 不可写直接返回明确错误，不硬写
2. **写后读回验证** —— 校验 `IsSupervised` 值和 `SkipSetup` 项数
3. **失败带 errno** —— 不是笼统的"失败"，而是具体错误码
4. **purplebuddy 双通道** —— CFPreferences 优先，失败退回文件写
5. **诊断模式** —— 先看清楚再动手

---

## 已知限制

| 限制 | 说明 |
|------|------|
| 无法绕过内核权限 | iOS 14 没有 MacDirtyCow，写 `SystemGroup` 容器可能失败 |
| 需要手动重启 | App 内不能自动重启（需要 root 权限调 `reboot`） |
| 描述文件安装 | 需要走系统「设置」安装，不能静默 |

---

## 如果诊断显示不可写怎么办

用电脑端的 Python 工具（我们之前验证过可用）：

```bash
python ota_supervision_tool.py enable --org "你的组织名"
```

它走的是**备份恢复**机制，绕过了文件系统权限问题，
在 iOS 14 上实测可以写入（`SystemDomainsVersion=17.0`）。
