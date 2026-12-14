# 手机软件包安装器 MobileInstaller

面向 macOS 的本地手机软件包安装工具。自动识别连接的手机设备（HarmonyOS / Android / iOS），提供拖拽式安装包载入入口，完成包类型与结构校验后点亮安装按钮，一键执行安装并以弹窗反馈结果。

- 目标系统：macOS 14.0 及以上
- 技术栈：SwiftUI + AppKit，SwiftPM 可执行目标，手写 `Info.plist`，shell 脚本打包 `.app`
- 不使用 App Sandbox（需调用内置 CLI 并访问任意路径的安装包）
- **安装即用**：`hdc` 与 `adb` 随应用包内置，iOS 走系统 `MobileDevice.framework`；全新 macOS 无需安装 Xcode、DevEco Studio、Android SDK 即可使用全部安装功能

## 界面预览

截图取自真实运行状态：已连接一台 HarmonyOS 设备，载入 `entry-default-signed.hap` 并完成包校验。

主界面：顶部工具链状态条、左侧设备栏、主区拖拽入口与日志控制台、底部安装栏。

![主界面](docs/screenshots/01-main-window.png)

载入安装包后逐项校验通过，安装按钮点亮：

![安装包校验结果](docs/screenshots/02-package-validated.png)

| 设置窗口：工具链路径与覆盖安装 | 深色模式 |
| --- | --- |
| ![设置窗口](docs/screenshots/03-settings.png) | ![深色模式](docs/screenshots/04-main-window-dark.png) |

## 特性

| 能力 | 说明 |
| --- | --- |
| 三平台覆盖 | 鸿蒙 `.hap`、安卓 `.apk`、iOS `.ipa` 统一入口 |
| 零运行期依赖 | CLI 与依赖库全部随包内置，iOS 复用系统私有框架 |
| 安装前校验 | 扩展名、可读性、包结构、平台匹配、最低 API 版本逐项检查 |
| 错误码中文化 | 常见安装失败码映射为中文原因与处理建议 |
| 工具链可视化 | 顶部状态条实时显示来源（内置 / 外部 / 手动 / 系统内置）与版本 |
| 只显示在线设备 | 离线、未授权、未配对设备不占位，只写排查提示 |

## 快速开始

### 从源码构建

```bash
git clone git@github.com:rowencc/MobileInstaller.git
cd MobileInstaller
bash build.sh          # release 构建
open "dist/手机包安装器.app"
```

构建完成后可把 `dist/手机包安装器.app` 拖入「应用程序」目录使用。

### 环境要求

| 场景 | 要求 |
| --- | --- |
| 构建期 | macOS 14+；完整 Xcode 或 Command Line Tools（Swift 5.9+）；无需其他 SDK |
| 运行期 | macOS 14+，无任何额外依赖 |

首次打开若被 Gatekeeper 拦截：

```bash
xattr -dr com.apple.quarantine "手机包安装器.app"
```

## 一、功能一览

### 1. 设备识别

| 平台 | 探测命令 | 识别内容 |
| --- | --- | --- |
| 鸿蒙 | `hdc list targets` + `hdc shell param get` | 序列号、在线状态、型号、系统版本 |
| 安卓 | `adb devices -l` | 序列号、在线 / 未授权 / 离线状态、型号 |
| iOS | 系统 `MobileDevice.framework` 私有 API（`AMDCreateDeviceList` / `AMDeviceCopyValue` / `AMDeviceIsPaired`） | 设备名、UDID、产品类型、iOS 版本、配对状态 |

- 顶部工具链状态条实时展示 `hdc / adb / iOS 安装桥` 的就绪状态、来源（内置 / 手动 / 外部 / 系统内置）、版本与路径。
- 设备栏为空时给出分平台排查提示（含 `ioreg` 读取 USB 厂商 ID 的判断，识别"已插入但缺少工具链"的情况：华为 `0x12D1`、Apple `0x05AC`）。
- 每 5 秒轻量轮询（只读设备列表，不重复解析型号详情）；安装与校验过程中自动暂停轮询。

### 2. 安装包载入与校验

- 支持 `.hap`（鸿蒙）/ `.apk`（安卓）/ `.ipa`（iOS），可拖拽到主区域或点击选择文件。
- 校验项逐条展示，任一 `failed` 即不可安装。

| 校验项 | 规则 |
| --- | --- |
| 扩展名与包类型 | 仅接受 `.hap / .apk / .ipa` |
| 文件可读性与大小 | 存在、可读、大于 0 字节 |
| 包结构 | 以 `zipinfo` / `unzip -l` 列出条目并检查关键文件 |
| HAP | 必须包含 `module.json` 或 `pack.info` + `module.json` |
| APK | 必须包含 `AndroidManifest.xml` |
| IPA | 必须包含 `Payload/*.app/Info.plist` |
| 设备匹配 | 已选设备时，包类型必须与设备平台一致 |

- 解析出的元信息：包名 / Bundle ID、版本名与版本号、构建类型（release/debug）、HAP 最低 API 版本。
- 未选择设备时仍做结构校验，仅跳过平台匹配项。

### 3. 安装执行

| 平台 | 命令 |
| --- | --- |
| 鸿蒙 | `hdc -t <serial> install [-r] <path>` |
| 安卓 | `adb -s <serial> install [-r] <path>` |
| iOS | `MobileDevice.framework` 的 `AMDeviceInstallApplication`（应用内解包 IPA → 连接设备 → 配对校验 → 安装 `Payload/*.app`） |

- 覆盖安装由设置项控制（默认开启，对应 `-r`）。
- 安装前会用当前设备复检一次安装包，防止设备切换后误装。
- 安装超时默认 180 秒（可调 60–600 秒），超时强制终止并判失败。
- 命令输出逐行写入日志区；安装结束弹出结果窗口，失败时给出中文原因解释与处理建议。

### 4. 错误码中文映射

覆盖以下常见失败场景：

- 签名校验失败 / 签名不一致（`INSTALL_PARSE_FAILED_NO_CERTIFICATES`、`INSTALL_FAILED_UPDATE_INCOMPATIBLE`、`9568289`、`9568322`）
- 已存在更高版本（`INSTALL_FAILED_VERSION_DOWNGRADE`、`INSTALL_FAILED_ALREADY_EXISTS`）
- 用户拒绝 / 未授权（`INSTALL_FAILED_USER_RESTRICTED`、`device unauthorized`、`device offline`）
- 设备掉线 / 未连接（`no devices`、`device not found`、`[Empty]`）
- 存储空间不足（`INSTALL_FAILED_INSUFFICIENT_STORAGE`、`9568258`）
- 系统版本过低（`INSTALL_FAILED_OLDER_SDK`、`minAPIVersion` 不满足）
- 包损坏或解析失败（`INSTALL_PARSE_FAILED`、`failed to parse`）
- 超时被杀（进程被 `terminate`）

HAP 的 `minAPIVersion` 存在两种写法：平台编码值（如 `50004016`，真实 API 级别为 `16`）与纯 API 级别（如 `26`）。校验时会先归一化再与设备的 `const.ohos.apiversion` 比较，避免把高系统设备误判为低版本。

### 5. 界面与自适应

- 布局：`顶部工具链状态条 / [设备栏 | 主操作区] / 底部安装栏`。
- 最小窗口 960×620，默认 1120×720；设备栏固定 280pt，窗口宽度小于 1000pt 时自动折叠为 64pt（也可手动切换）。
- 拖拽区最小高度 160pt 并可向上弹性扩展；日志区最小 120pt，默认 200pt。
- 深色 / 浅色模式均使用语义色适配；仅保留状态色与 hover 反馈，无装饰性动画与扫光效果。
- 日志支持跟随尾部、复制全部、清空，并受"最大保留行数"设置约束。

### 6. 设置项（⌘,）

| 分组 | 设置 |
| --- | --- |
| 工具链 | `hdc` / `adb` 内置版本状态、手动路径覆盖、重新探测；iOS 安装桥显示系统框架状态（无需配置） |
| 安装 | 覆盖安装开关、安装超时秒数 |
| 日志 | 最大保留行数、清空日志 |

## 二、目录结构

```
MobileInstaller/
├── Package.swift                       # SwiftPM 清单（macOS 14+，Swift 6 语言模式）
├── build.sh                            # 编译 + 组装 .app + 内置工具链 + ad-hoc 签名
├── README.md
├── .gitignore
├── Vendor/
│   └── bin/                            # 内置工具来源（hdc / libusb_shared.dylib / adb）
├── Resources/
│   ├── Info.plist                      # 手写应用描述文件
│   ├── AppIcon.svg                     # 图标矢量源文件（1024×1024）
│   └── AppIcon.icns                    # 构建使用的图标资源
└── Sources/MobileInstaller/
    ├── App/
    │   ├── MobileInstallerApp.swift    # @main 入口、菜单命令、Settings 场景
    │   └── AppState.swift              # 全局状态：工具链、设备、包校验、安装、日志、轮询
    ├── Models/
    │   ├── DeviceModels.swift          # DeviceKind / DeviceInfo / 连接状态 / USB 提示
    │   ├── ToolModels.swift            # ToolKind / ToolSource / ToolInfo
    │   ├── PackageModels.swift         # PackageKind / CheckItem / PackageInfo / InstallResult
    │   └── AppSettings.swift           # UserDefaults 持久化偏好
    ├── Core/
    │   ├── ProcessRunner.swift         # Process 封装、逐行回调、超时、PATH 补全、which
    │   ├── ToolLocator.swift           # 内置优先的工具定位：内置 → 手动 → 系统框架 → 外部 → PATH
    │   ├── IOSDeviceBridge.swift       # dlopen MobileDevice.framework，枚举 / 配对 / IPA 安装
    │   ├── DeviceScanner.swift         # 鸿蒙 / 安卓 / iOS 设备扫描与 USB 兜底
    │   ├── PackageInspector.swift      # 包类型、结构、元信息校验
    │   ├── Installer.swift             # 安装命令构建与执行
    │   ├── ErrorCodeMapper.swift       # 错误码中文解释
    │   └── LogStore.swift              # 日志存储与截断
    └── Views/
        ├── Theme.swift                 # 布局常量、语义色、通用小组件
        ├── ContentView.swift           # 主界面骨架与窗口自适应
        ├── ToolchainStatusBar.swift    # 顶部工具链状态条
        ├── DeviceSidebarView.swift     # 左侧设备栏（含折叠态）
        ├── DropZoneView.swift          # 拖拽 / 选择安装包
        ├── PackageSummaryView.swift    # 包信息与校验明细
        ├── LogConsoleView.swift        # 日志控制台
        ├── InstallBarView.swift        # 底部安装栏
        ├── ResultSheetView.swift       # 安装结果弹窗
        └── SettingsView.swift          # 设置窗口
```

## 三、构建与运行

```bash
bash build.sh          # release 构建
bash build.sh --debug  # 调试构建
open "dist/手机包安装器.app"
```

构建流程：

`swift build -c release` → 复制可执行文件到 `Contents/MacOS` → 复制 `hdc` / `libusb_shared.dylib` / `adb` 到 `Contents/Resources/bin` → 用 `install_name_tool` 把 `hdc` 的 `@rpath/libusb_shared.dylib` 改为 `@executable_path/libusb_shared.dylib` → 清理扩展属性（`xattr -c`）→ 逐文件 ad-hoc 签名 → 写入 `Info.plist` / `PkgInfo` → 复制图标 → 整包 ad-hoc 签名 → 输出 `dist/手机包安装器.app`。

构建期可覆盖的内置工具来源：

```bash
HDC_SOURCE=/path/to/hdc \
LIBUSB_SOURCE=/path/to/libusb_shared.dylib \
ADB_SOURCE=/path/to/adb \
bash build.sh
```

来源优先级为：环境变量 → 工程内 `Vendor/bin` → 本机已安装的 SDK（DevEco Studio / Android platform-tools）。

## 四、工具链说明

### 1. 内置工具链

应用包内自带以下二进制，位于 `Contents/Resources/bin/`：

| 文件 | 版本 | 架构 | 说明 |
| --- | --- | --- | --- |
| `hdc` | 3.2.0f | arm64 | 鸿蒙设备扫描与安装；通过 `@executable_path/libusb_shared.dylib` 引用同目录库 |
| `libusb_shared.dylib` | — | arm64 | `hdc` 的 USB 依赖库，随包内置 |
| `adb` | 37.0.1（1.0.41） | universal（x86_64 + arm64） | 安卓设备扫描与安装；仅依赖系统库，可独立运行 |

iOS 侧不内置任何二进制：使用 macOS 系统自带的 `/System/Library/PrivateFrameworks/MobileDevice.framework`，通过 `dlopen` + C 函数指针调用 `AMDCreateDeviceList`、`AMDeviceCopyValue`、`AMDeviceIsPaired`、`AMDeviceValidatePairing`、`AMDeviceInstallApplication` 等私有 API，实现设备枚举、配对状态判断与 IPA 安装。

### 2. 探测优先级

`hdc` / `adb` 按以下顺序定位，命中即用，返回值带来源标识：

1. 设置中手动指定的绝对路径（`手动`）
2. 应用内置 `Contents/Resources/bin/`（`内置`）
3. 外部常见安装位置（`外部`）：`~/Library/Huawei/Sdk/**/toolchains/hdc`、`/Applications/DevEco-Studio.app/Contents/sdk/**/toolchains/hdc`、`~/Library/Android/sdk/platform-tools/adb`、`/opt/homebrew/bin/*`、`/usr/local/bin/*`
4. `PATH` 中查找（`外部`）

iOS 安装桥固定为系统框架（`系统内置`），不可也无需手动指定路径。

### 3. 异常处理

- 内置二进制缺失：显示红色「缺失」，提示内置文件不在应用包内并给出已尝试路径
- 架构不匹配（如在 Intel Mac 上运行 arm64-only 的 `hdc`）：显示「架构不匹配」，说明该二进制不适用于当前机型，不会崩溃
- 内置二进制无法执行：显示「无法执行」并附带进程输出
- 以上任一情况都可退回手动路径覆盖或外部工具

## 五、已知边界

- iOS 安装需设备已信任并配对；设备未解锁、未配对、未信任时，界面会给出明确中文提示（未找到设备 / 未配对 / 配对校验失败 / 设备锁定），不会崩溃。
- iOS 安装走系统私有 API，无需 Xcode，但需 macOS 允许该应用访问 USB 设备（首次连接时系统可能提示）。
- `.ipa` 必须为已签名可安装包，企业证书失效等签名问题由错误码映射给出提示，工具不做重签。
- 鸿蒙 release 签名包若不在设备信任的应用源内，`hdc install` 会返回 `9568322 signature verification failed due to not trusted app source`，需重新签名或经应用市场渠道分发。
- 设备型号与系统版本的详细信息依赖各平台 CLI 输出格式，若厂商工具输出结构变更，仅影响型号展示，不影响安装主流程。
- 内置 `hdc` 为 arm64，Intel Mac 需通过 `HDC_SOURCE` 指定 x86_64 版本。
- 本工具不联网、不上传任何数据。

## 常见问题

**设备列表为空？**

先确认设备已解锁并允许 USB 调试：

```bash
# 安卓
adb kill-server && adb start-server && adb devices
# 鸿蒙
hdc kill && hdc start && hdc list targets
# 判断是否插上但缺工具链（华为 0x12D1 / Apple 0x05AC）
ioreg -p IOUSB -l -w 0 | grep -i "idVendor"
```

**提示签名校验失败或 `9568322`？**

包本身可安装性没问题，是设备不信任该签名来源。用 DevEco Studio 重新生成调试签名，或走应用市场渠道分发。

**不想用内置工具？**

设置里手动指定 `hdc` / `adb` 绝对路径即可覆盖内置版本。

## 许可证

本仓库暂未附带开源许可证文件，默认保留所有权利。如需在其它项目中使用，请先联系作者获得授权。

内置的 `hdc`、`adb`、`libusb` 二进制版权归各自上游项目（OpenHarmony / Android SDK Platform-Tools / libusb）所有，仅随应用打包分发。
