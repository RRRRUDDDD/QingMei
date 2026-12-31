# QingMei（青梅）

竹马（[zhumavip.com](https://www.zhumavip.com/)）第三方多端学习客户端，支持 Windows 与 Android，覆盖法考（`104`）和法硕（`90`）备考，不含商城、广告及第三方统计埋点。

仓库地址：[https://github.com/RRRRUDDDD/QingMei](https://github.com/RRRRUDDDD/QingMei)

---

## 功能与特点

- **原生多端架构**：前端基于 Flutter（Material 3，支持浅色 / 深色 / 跟随系统，与 5 套机考主题独立），业务层通过 C-ABI FFI 调用 Rust 核心（协议签名、SQLite / FTS5 离线法条、加密会话与离线答题同步）。
- **多尺寸适配**：
  - **Windows（`>= 1200dp`）**：自定义无边框标题栏、可折叠侧栏、`Ctrl+K` 快捷搜索与机考快捷键。
  - **平板（`600–1199dp`）**：`NavigationRail` + 抽屉导航，宽屏支持双栏浏览。
  - **Android 手机（`< 600dp`）**：底部 5 栏导航（首页 / 题库 / 课程 / 错题本 / 法条）、手势安全区与窄屏验证码适配。
- **核心学习模块**：题库练习、历年真题、精选案例、智能组卷、搜题单题直达、主观题 AI 批改、错题/收藏/笔记、离线法条检索与速记卡片、课程学习（含 AI 总结、讲义下载、课后练习、课程笔记与学习时长榜）、学习计划/课表/答疑/通知及资讯经验贴。
- **合规播放与登录**：双端统一采用 `flutter_inappwebview` 承载播放与安全验证——腾讯云加密点播（课程视频与名师解析）严格加载官方 TCPlayer v5.1.0 容器（`v_cube.license` 与动态水印），直链音视频走原生 HTML5 `<video>` + `hls.js`，内置单一控制栏、真全屏/防息屏与纯音频热切换；外部仅保留学习工具条（±15 秒、时间戳笔记、纯音频与全屏）。登录支持官方 App 扫码，以及隔离 WebView 内人工完成阿里云 Captcha 2.0 校验的短信登录。

---

## 目录结构

```text
QingMei/
├── crates/
│   ├── qingmei-shared/      # 共享 DTO、枚举与偏好配置
│   ├── qingmei-core/        # 上游协议客户端、HMAC-SHA256 动态签名、SQLite/FTS5 与离线同步
│   ├── qingmei-service/     # 86 个业务接口编排、加密凭证存储、zhuma.db 自动迁移与后台同步
│   ├── qingmei-ffi/         # C-ABI JSON-RPC 动态库（qingmei_ffi.dll / libqingmei_ffi.so）
│   └── qingmei-cli/         # 命令行只读检查工具
├── apps/
│   ├── qingmei-flutter/     # 主客户端（Windows qingmei.exe + Android com.qingmei.app）
│   └── qingmei-app/         # 早期 Tauri v2 + Leptos 兼容工程
└── docs/
    ├── protocol-spec.md     # 上游接口协议与签名规范
    └── ipc-contract.md      # 86 个业务接口与 FFI 契约
```

> 本地数据库统一为 `qingmei.db`。首次启动若检测到旧版 `zhuma.db` 且不存在 `qingmei.db`，会自动迁移草稿、偏好设置与离线法条索引。

---

## 本地构建与验证

### 1. Rust 测试与 FFI 编译

```powershell
# 全仓单元测试与集成测试
cargo test --workspace

# 编译 Windows FFI 动态库并放入 Flutter 原生目录
cargo build -p qingmei-ffi --release
New-Item -ItemType Directory -Force apps/qingmei-flutter/windows/native | Out-Null
Copy-Item -Force target/release/qingmei_ffi.dll apps/qingmei-flutter/windows/native/qingmei_ffi.dll

# 编译 Android arm64 FFI 动态库并放入 jniLibs（需先设置 ANDROID_NDK_HOME）
$ndkBin = "$env:ANDROID_NDK_HOME\toolchains\llvm\prebuilt\windows-x86_64\bin"
$env:CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER = "$ndkBin\aarch64-linux-android24-clang.cmd"
$env:CC_aarch64_linux_android  = "$ndkBin\aarch64-linux-android24-clang.cmd"
$env:CXX_aarch64_linux_android = "$ndkBin\aarch64-linux-android24-clang++.cmd"
$env:AR_aarch64_linux_android  = "$ndkBin\llvm-ar.exe"
cargo build -p qingmei-ffi --target aarch64-linux-android --release
New-Item -ItemType Directory -Force apps/qingmei-flutter/android/app/src/main/jniLibs/arm64-v8a | Out-Null
Copy-Item -Force target/aarch64-linux-android/release/libqingmei_ffi.so apps/qingmei-flutter/android/app/src/main/jniLibs/arm64-v8a/libqingmei_ffi.so
```

### 2. Flutter 检查、测试与打包

```powershell
cd apps/qingmei-flutter

flutter pub get
flutter analyze
flutter test

# 构建 Windows 应用（产物含 qingmei.exe + qingmei_ffi.dll）
flutter build windows --release

# 构建 Android arm64 APK（包名 com.qingmei.app，内置 libqingmei_ffi.so）
flutter build apk --release --target-platform android-arm64
```

> 平台构建说明：
> - `apps/qingmei-flutter/pubspec.yaml` 已配置在非 Windows 平台跳过 `cnativeapi` 原生构建，Linux CI 执行 `flutter test` 无需 GTK3/X11 开发头，Android APK 也不会打入无用桌面库。
> - 双端 WebView 统一使用 `flutter_inappwebview`（Windows 端使用 WebView2 运行时并将数据目录隔离至应用可写目录，构建时需 `nuget`；无需 `media_kit` / `libmpv` 重型原生解码库）。

### 3. CLI 只读调试

```powershell
cargo run -p qingmei-cli -- --help
```

### 4. GitHub Actions CI/CD

工作流配置见 [`.github/workflows/build-release.yml`](.github/workflows/build-release.yml)：
- 推送 `main` 或发起 PR 时自动运行 `cargo test --workspace`、构建双端 FFI 与 Flutter 产物（`QingMei-Windows-x64.zip`、`QingMei-Android-arm64.apk`）。
- 推送 `v*` 标签（如 `git tag v0.2.0 && git push origin v0.2.0`）时自动创建 GitHub Release 并附带双端安装包。

---

## 安全与合规

1. **非官方声明**：本项目为个人学习与技术研究性质的第三方开源客户端，与众合教育 / 竹马官方无隶属或授权关系；所有课程、题库与资讯版权归原权利方所有。
2. **零绕过原则**：
   - 腾讯云加密点播严格经由官方 TCPlayer 容器（`v_cube.license` 与动态水印）播放，不提供解密、下载抓流或去水印功能。
   - 短信风控仅通过隔离 WebView 加载官方阿里云 Captcha 2.0 由用户手动完成校验，或使用官方 App 扫码登录。
3. **本地隐私**：登录凭证经 Windows DPAPI / Android AES-256-GCM 加密后仅保存在本机应用数据目录，不向第三方服务器上报数据。

---

## 许可证

基于 [MIT License](Cargo.toml) 开源。
