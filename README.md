# QingMei（青梅）

> **竹马（[`zhumavip.com`](https://www.zhumavip.com/)）第三方真原生多端（Windows + Android）去商城纯净学习客户端**
>
> **Flutter 真原生表现层（Google Material Design 3 青梅雅翠 × NotebookLM）+ Rust 共享核心与 C-ABI FFI（100% 复用网络协议、HMAC 动态签名、SQLite/FTS5 与离线同步）**
>
> 代码仓库：[`https://github.com/RRRRUDDDD/QingMei`](https://github.com/RRRRUDDDD/QingMei)

---

## 项目简介与设计理念

**QingMei（青梅）** 是面向法律职业资格考试（法考 `104`）与法律硕士联考（法硕 `90`）备考者打造的多端纯净学习客户端。新版主客户端位于 `apps/qingmei-flutter`，彻底告别整页 WebView，采用 **Flutter（Impeller / Skia GPU 直绘）+ Rust 共享服务层（`qingmei-service` + `qingmei-ffi`）** 双层原生架构：

- **青梅雅翠 MD3 × NotebookLM 设计语言**：以 `#006A60` 派生完整 HCT 莫奈色板，结合 NotebookLM 低饱和外画布（浅色 `#EFF4F3` / 深色 `#0E1413`）+ 24dp 超大圆角纸面工作舱；支持三态明暗模式（跟随系统 / 浅色 / 深色，持久化到 SQLite），并与 5 套官方 CBT 机考主题完全独立。
- **三端自适应原生交互（PC / Pad / Phone）**：
  - **Windows PC（`>= 1200dp`）**：原生自定义无边框标题栏（普通页、登录页、全屏机考页均支持拖拽、双击最大化及最小化/最大化/关闭）、可折叠侧栏（`264dp ↔ 80dp`）、`Ctrl+K` 全局命令面板与键盘快捷键。
  - **Pad 平板（`600–1199dp`）**：左侧 `80dp` 原生 `NavigationRail` + 全量侧滑 `NavigationDrawer`，横屏 `>= 840dp` 自动开启 Master-Detail 双栏布局。
  - **Android 手机（`< 600dp`，精调 `360dp` 窄屏）**：Edge-to-Edge 透明状态栏与手势条安全区、底部 5-Tab 原生 `NavigationBar`（工作台 / 题库 / 课程 / 错题本 / 法条）、边缘侧滑抽屉与可拖拽 `ModalBottomSheet`。
- **纯净学习、零商业干扰与零第三方埋点**：无商城、无弹窗导流、无美洽 / 百度统计 / Sentry。
- **合规课程播放**：直链音视频走 100% 原生硬件解码播放器（`media_kit`）；腾讯云加密点播严格遵守零 DRM 绕过原则，仅在 16:9 视频画面区承载官方 TCPlayer 容器，全部外部控制条与 21 个业务页面均为 100% Flutter 原生 Widget。

---

## 仓库双层原生架构

```text
QingMei（e:\Downloads\zhuma）
├── crates/
│   ├── qingmei-shared/      # 跨端共享强类型 DTO、枚举与偏好配置（含 UiThemeMode）
│   ├── qingmei-core/        # 协议客户端、HMAC-SHA256 动态签名、SQLite + FTS5、离线同步引擎
│   ├── qingmei-service/     # 零 Tauri 依赖的服务编排层：全部 86 个业务接口、加密会话存储、zhuma.db 自动迁移、后台同步
│   ├── qingmei-ffi/         # C-ABI 异步 JSON-RPC 动态库（Windows: qingmei_ffi.dll / Android: libqingmei_ffi.so）
│   └── qingmei-cli/         # 命令行只读冒烟与调试工具
├── apps/
│   ├── qingmei-flutter/     # 主客户端：Flutter 真原生三端应用（Windows qingmei.exe + Android com.qingmei.app）
│   └── qingmei-app/         # 原 Tauri v2 + Leptos WASM 兼容工程（同步更名为 qingmei-app / qingmei-ui）
└── docs/
    ├── protocol-spec.md     # 上游接口协议与签名规范
    └── ipc-contract.md      # 86 个业务接口契约文档
```

> 本地数据库统一为 `qingmei.db`；首次启动时若检测到历史 `zhuma.db` 且不存在 `qingmei.db`，会自动完整复制迁移，保留历史刷题草稿、偏好设置与离线法条索引。

---

## 本地构建与验证指南

### 1. Rust 工作区测试与双端 FFI 编译

```powershell
# 全仓单元测试与集成测试
cargo test --workspace

# 编译 Windows 动态库 (target/release/qingmei_ffi.dll)
cargo build -p qingmei-ffi --release

# 编译 Android arm64 动态库 (target/aarch64-linux-android/release/libqingmei_ffi.so)
$ndkBin = "D:\Android\Sdk\ndk\30.0.16248370\toolchains\llvm\prebuilt\windows-x86_64\bin"
$env:CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER = "$ndkBin\aarch64-linux-android24-clang.cmd"
$env:CC_aarch64_linux_android  = "$ndkBin\aarch64-linux-android24-clang.cmd"
$env:CXX_aarch64_linux_android = "$ndkBin\aarch64-linux-android24-clang++.cmd"
$env:AR_aarch64_linux_android  = "$ndkBin\llvm-ar.exe"
cargo build -p qingmei-ffi --target aarch64-linux-android --release
```

### 2. Flutter 静态分析、自动化测试与双端构建

```powershell
cd apps/qingmei-flutter

# 静态分析与自动化测试（含三端断点、三态主题、FFI 编解码）
flutter analyze
flutter test

# 构建 Windows 原生桌面应用（产物含 qingmei.exe + qingmei_ffi.dll）
flutter build windows

# 构建 Android arm64 APK（包名 com.qingmei.app，内置 libqingmei_ffi.so）
flutter build apk --target-platform android-arm64
```

### 3. CLI 只读冒烟测试

```powershell
cargo run -p qingmei-cli -- --help
```

### 4. GitHub Actions 自动构建与发布

仓库已配置 [`.github/workflows/build-release.yml`](.github/workflows/build-release.yml)：
- 推送到 `main` 或发起 PR 时自动运行 `cargo test --workspace`、构建双端 FFI 与 Flutter（Windows x64 ZIP + Android arm64 APK）并上传 CI 产物。
- 推送 `v*` 标签（例如 `git tag v0.2.0 && git push origin v0.2.0`）时自动发布 GitHub Release 并附带双端安装包。

---

## 安全与合规说明

1. **非官方第三方客户端声明**：本项目（QingMei / 青梅）为个人学习与技术研究性质的第三方开源客户端，与众合教育 / 竹马官方无任何隶属、授权或商业合作关系；所有课程、题库与资讯内容版权均归原权利方所有。
2. **严格遵守平台安全边界**：
   - **零 DRM 绕过**：腾讯云加密点播严格经由官方授权的 TCPlayer 容器（`v_cube.license` + 动态水印）播放，不提供任何视频解密、抓取或去水印功能。
   - **零验证码绕过**：短信登录触发风控时，仅通过隔离 WebView 弹窗承载官方 Aliyun Captcha 2.0 组件由用户本人手动完成人机校验并回传 `captchaVerifyParam`，或引导使用官方众合教育 / 竹马 App 扫码登录。
3. **本地隐私保护**：登录凭证仅以 Windows DPAPI / Android AES-256-GCM 加密存储于本机应用数据目录，不向任何第三方服务器上报数据。

---

## 许可证

本项目基于 [MIT License](Cargo.toml) 开源。
