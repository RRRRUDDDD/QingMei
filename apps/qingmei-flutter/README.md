# QingMei Flutter Client (`apps/qingmei-flutter`)

QingMei（青梅）的 Windows + Android 主客户端，界面基于 Flutter Material 3，业务接口通过 Dart `Isolate` + `dart:ffi` 调用 Rust 共享库（`crates/qingmei-ffi`）。

完整项目架构、上游协议与接口契约见根目录文档：
- [项目总览](../../README.md)
- [接口契约（86 个方法）](../../docs/ipc-contract.md)
- [上游协议规范](../../docs/protocol-spec.md)

## 运行与构建

启动或打包前需先在仓库根目录编译并放入对应平台的 Rust FFI 动态库：
- **Windows**：`windows/native/qingmei_ffi.dll`
- **Android arm64**：`android/app/src/main/jniLibs/arm64-v8a/libqingmei_ffi.so`

具体编译命令见根目录 [README.md](../../README.md#本地构建与验证)。准备好动态库后在本目录执行：

```powershell
flutter pub get
flutter analyze
flutter test

# Windows
flutter build windows --release

# Android arm64
flutter build apk --release --target-platform android-arm64
```

## 平台兼容说明

- `pubspec.yaml` 中通过 `hooks.user_defines.cnativeapi.skip_platforms` 跳过非 Windows 平台的 `window_manager` 原生构建。
- `windows/CMakeLists.txt` 已针对 MSVC 14.52+（VS 18）为 `webview_windows_plugin` 定义 `_SILENCE_EXPERIMENTAL_COROUTINE_DEPRECATION_WARNINGS`。
