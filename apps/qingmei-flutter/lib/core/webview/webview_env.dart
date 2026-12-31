import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:path_provider/path_provider.dart';

/// Shared WebView runtime helpers for QingMei across Windows (WebView2) and Android (WebView).
///
/// Centralizes:
/// - Single writable `WebViewEnvironment` userDataFolder on Windows (prevents access violations
///   when installed under read-only directories such as `Program Files`).
/// - WebView2 Evergreen Runtime availability checks on Windows 10/11.
/// - Reusable loopback HTTP host (`http://127.0.0.1:<port>/`) for Windows WebView2 so
///   Tencent Cloud TCPlayer `v_cube.license` (which whitelists `127.0.0.1` / `localhost`)
///   and Aliyun Captcha 2.0 run on a real HTTP origin.
class QingMeiWebViewEnv {
  QingMeiWebViewEnv._();

  static WebViewEnvironment? _windowsEnv;
  static Future<WebViewEnvironment?>? _windowsEnvFuture;
  static bool _checkedRuntime = false;
  static String? _runtimeVersion;

  static bool get isTestEnv =>
      !kIsWeb && Platform.environment.containsKey('FLUTTER_TEST');

  static bool get isAndroid => !kIsWeb && Platform.isAndroid;

  static bool get isWindows => !kIsWeb && Platform.isWindows;

  static bool get isSupportedPlatform => !kIsWeb && (Platform.isAndroid || Platform.isWindows);

  /// Checks whether Windows WebView2 Runtime is installed (returns `null` if missing).
  static Future<String?> getWindowsWebView2Version() async {
    if (!isWindows || isTestEnv) return null;
    if (_checkedRuntime) return _runtimeVersion;
    try {
      _runtimeVersion = await WebViewEnvironment.getAvailableVersion();
    } catch (_) {
      _runtimeVersion = null;
    } finally {
      _checkedRuntime = true;
    }
    return _runtimeVersion;
  }

  /// Lazily creates and caches a shared Windows `WebViewEnvironment` pointing to a writable
  /// per-user data directory (`<ApplicationSupport>/webview2_data`).
  ///
  /// Returns `null` on non-Windows platforms or when WebView2 runtime is missing.
  static Future<WebViewEnvironment?> ensureWindowsEnvironment() {
    if (!isWindows || isTestEnv) return Future.value(null);
    if (_windowsEnv != null) return Future.value(_windowsEnv);
    return _windowsEnvFuture ??= _createWindowsEnvironment();
  }

  static Future<WebViewEnvironment?> _createWindowsEnvironment() async {
    try {
      final version = await getWindowsWebView2Version();
      if (version == null || version.isEmpty) {
        return null;
      }
      final supportDir = await getApplicationSupportDirectory();
      final dataDir = Directory('${supportDir.path}${Platform.pathSeparator}webview2_data');
      if (!dataDir.existsSync()) {
        await dataDir.create(recursive: true);
      }
      final env = await WebViewEnvironment.create(
        settings: WebViewEnvironmentSettings(
          userDataFolder: dataDir.path,
        ),
      );
      _windowsEnv = env;
      return env;
    } catch (_) {
      _windowsEnvFuture = null;
      return null;
    }
  }
}

/// Lightweight single-page loopback HTTP server (`http://127.0.0.1:<port>/`) used on Windows
/// WebView2 so HTML payloads load from a standard `127.0.0.1` HTTP origin.
class LoopbackHtmlHost {
  HttpServer? _server;
  String _html = '';
  int _revision = 0;

  int? get port => _server?.port;

  String get currentUrl => 'http://127.0.0.1:${_server!.port}/?v=$_revision';

  /// Binds the loopback server (if not already bound) and serves [html].
  Future<String> serve(String html) async {
    _html = html;
    _revision += 1;
    if (_server == null) {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      _server = server;
      server.listen((request) {
        request.response.headers
          ..contentType = ContentType('text', 'html', charset: 'utf-8')
          ..set(HttpHeaders.cacheControlHeader, 'no-store, no-cache, must-revalidate');
        request.response.write(_html);
        request.response.close();
      });
    }
    return currentUrl;
  }

  Future<void> close() async {
    final s = _server;
    _server = null;
    if (s != null) {
      await s.close(force: true);
    }
  }
}
