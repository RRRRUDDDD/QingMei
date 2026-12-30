# QingMei（青梅）

> **竹马（[`zhumavip.com`](https://www.zhumavip.com/)）第三方全栈纯 Rust 多端（Windows + Android）去商城纯净学习客户端**
>
> 代码仓库：[`https://github.com/RRRRUDDDD/QingMei`](https://github.com/RRRRUDDDD/QingMei)

---

## 项目简介与设计理念

**QingMei（青梅）** 是面向法律职业资格考试（法考）与法律硕士联考（法硕）备考者打造的全栈纯 Rust 第三方客户端，基于 **Tauri v2 + Leptos CSR (WASM) + Rustls + SQLite FTS5** 构建，一次编写覆盖 **Windows 桌面端** 与 **Android 移动端**。

核心设计原则：

- **纯净学习、零商业干扰**：彻底剥离商城、课程推荐弹窗、图书售卖、积分兑换、购物车、订单绑定、优惠券、VIP 营销页与 App 导流横幅。
- **彻底去第三方埋点**：不集成美洽客服（Meiqia）、百度统计（hm.baidu.com）与 Sentry 商业追踪 SDK。
- **全栈纯 Rust 架构**：网络协议、动态请求签名、本地 SQLite 缓存与 FTS5 索引、断网草稿同步队列以及前端 WASM UI 均由 Rust 实现，无 OpenSSL 依赖（统一采用 `rustls`）。
- **离线优先、平滑同步**：支持离线电子法条检索与断网刷题暂存，恢复网络后自动补传作答草稿与学习进度。

---

## 核心特性清单

- **法考（`104`）+ 法硕（`90`）双考种全覆盖**：顶部 / 侧边栏一键切换考种，实时同步对应考种的备考倒计时、题库大厅、公开课、课程与资讯数据。
- **5 套官方机考主题 CBT 模拟**：
  - 还原官方 5 套机考配色主题（经典蓝、护眼绿、羊皮纸、高对比、暗夜模式）与动态字号缩放。
  - 支持客观题与主观题双栏布局、案例材料逐句划词高亮、标记疑难、实时答题卡与一键唤起内嵌电子法条检索抽屉。
- **SQLite FTS5 离线电子法条**：
  - 内置《法律法规汇编》离线索引，支持多关键词空格组合检索与高亮命中片段，断网环境下依然毫秒级响应。
- **985 背诵卡片**：
  - 翻转记忆卡片、按掌握状态（未掌握 / 已掌握 / 重点卡片）筛选，支持桌面快捷键（`Space` 翻转、`←`/`→` 切换、`1`/`2`/`3` 标记）。
- **断网刷题草稿队列与联网自动同步**：
  - 刷题过程本地 SQLite 自动暂存草稿；顶部同步状态徽章实时反馈待同步 / 同步中 / 失败条数，支持手动一键触发补传与联网自动同步。
- **课程学习与官方 TCPlayer 播放**：
  - 完整接入我的课程、公开课、课程表（4 状态日历圆点）、观看历史、课程笔记（独立于题库笔记）、学习计划、专业答疑、我的通知、效果测试、法考 18 类人群经验贴与备考资讯。
  - 通过官方 TCPlayer 桥接支持多倍速视频播放、纯音频后台听课模式、AI 课程重点节点跳转与观看进度续播。
- **双端自适应界面**：
  - 桌面端（`>= 960px`）采用可折叠左侧导航栏 + 顶栏布局；移动端 / Android（`< 960px`）自动切换为底部 5 标签导航 + 抽屉菜单，适配 `360dp` 小屏手机。

---

## 全栈纯 Rust 5-Crate 架构

```text
QingMei（e:\Downloads\zhuma）
├── crates/
│   ├── zhuma-shared/        # 跨端共享强类型 DTO、错误模型与枚举（Native + wasm32 通用）
│   ├── zhuma-core/          # 协议客户端、HMAC-SHA256 动态签名、SQLite/FTS5 存储、离线同步引擎
│   └── zhuma-cli/           # 命令行只读冒烟与调试工具（无需图形界面验证公共接口与法条索引）
├── apps/zhuma-app/
│   ├── ui/                  # Leptos 0.7 (CSR / wasm32-unknown-unknown) 响应式前端（crate: zhuma-ui）
│   └── src-tauri/           # Tauri v2 桌面端 + Android 宿主与全部 IPC 命令桥接（crate: zhuma-app）
└── docs/
    ├── protocol-spec.md     # 只读分析整理的接口协议与签名规范
    └── ipc-contract.md      # src-tauri <-> zhuma-ui Tauri IPC 契约文档
```

> 说明：为保持 Rust Workspace 与 Android 包标识稳定，内部 crate 名称沿用 `zhuma-*`，Android `applicationId` 保持为 `com.zhuma.pureclient`，对外应用名称与窗口标题统一为 **QingMei（青梅）**。

---

## 本地构建与运行指南

### 环境依赖

- **Rust Toolchain**：`rustup`（Rust `1.95+`），并安装目标：
  - `rustup target add wasm32-unknown-unknown`
  - Android 构建需额外安装：`rustup target add aarch64-linux-android`
- **前端构建工具**：`trunk`（`cargo install trunk`）
- **Tauri CLI**：`cargo install tauri-cli --version "^2"`
- **Android 工具链**（仅构建 APK 需要）：JDK 21、Android SDK 与 Android NDK

### 1. 构建前端 WASM 资源

```powershell
cd apps/zhuma-app/ui
trunk build
```

### 2. 工作区代码检查与单元测试

```powershell
cargo fmt --all -- --check
cargo clippy --workspace --all-targets -- -D warnings
cargo test --workspace
cargo check -p zhuma-ui --target wasm32-unknown-unknown
```

### 3. 运行 / 构建 Windows 桌面端

```powershell
cd apps/zhuma-app/src-tauri
# 开发模式
cargo tauri dev
# 发布构建
cargo tauri build
```

### 4. 构建 Android APK（`aarch64`）

```powershell
$env:ANDROID_HOME = "D:\Android\Sdk"
$env:NDK_HOME     = "D:\Android\Sdk\ndk\30.0.16248370"
$env:JAVA_HOME    = "C:\Program Files\Java\jdk-21"

cd apps/zhuma-app/src-tauri
cargo tauri android build --apk --debug --target aarch64
```

生成的 Debug APK 位于：
`apps/zhuma-app/src-tauri/gen/android/app/build/outputs/apk/universal/debug/app-universal-debug.apk`

### 5. CLI 只读冒烟测试

```powershell
cargo run -p zhuma-cli -- --help
```

可使用 `zhuma-cli` 对公开 CDN 接口（法考倒计时、公开课、经验贴、备考资讯、电子法条版本等）执行非破坏性的只读连通性验证。

---

## 安全与合规说明

1. **非官方第三方客户端声明**：本项目（QingMei / 青梅）为个人学习与技术研究性质的第三方开源客户端，与众合教育 / 竹马官方无任何隶属、授权或商业合作关系；所有课程、题库与资讯内容版权均归原权利方所有。
2. **严格遵守平台安全边界**：
   - **零 DRM 绕过**：视频与音频播放均严格通过官方授权的 TCPlayer 播放流程与合法会话令牌进行，不提供任何视频抓取、解密或去水印功能。
   - **零验证码绕过**：短信登录触发风控时，仅展示官方 Aliyun Captcha 2.0 人工安全校验提示，或引导使用官方众合 App 扫码登录，绝不包含任何自动打码或风控绕过逻辑。
   - **仅只读冒烟**：项目自动化检测与示例命令均限于公开只读接口，绝不自动篡改或写入用户线上业务数据。
3. **本地隐私保护**：登录凭证仅加密持久化于本机应用数据目录，不向任何除竹马官方服务端之外的第三方服务器上传用户数据。

---

## 许可证

本项目基于 [MIT License](Cargo.toml) 开源。
