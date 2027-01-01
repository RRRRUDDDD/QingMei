import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:path_provider/path_provider.dart';

/// Shared WebView runtime & security helpers for QingMei across Windows (WebView2)
/// and Android (WebView), shared by both Material and Cupertino widgets.
///
/// Centralizes:
/// - Single writable `WebViewEnvironment` userDataFolder on Windows (prevents access violations
///   when installed under read-only directories such as `Program Files`).
/// - WebView2 Evergreen Runtime availability checks on Windows 10/11.
/// - Aliyun Captcha 2.0 `scriptUrl` HTTPS + domain whitelist validation.
/// - Navigation URL policies (`shouldOverrideUrlLoading`) for captcha & lesson player WebViews.
/// - Reusable token-gated loopback HTTP host (`http://127.0.0.1:<port>/<token>/index.html`)
///   for Windows WebView2.
class QingMeiWebViewEnv {
  QingMeiWebViewEnv._();

  /// Official fallback Aliyun Captcha 2.0 SDK URL.
  static const String defaultAliyunCaptchaScriptUrl =
      'https://o.alicdn.com/captcha-frontend/aliyunCaptcha/AliyunCaptcha.js';

  /// Strict host whitelist for the Aliyun Captcha 2.0 SDK script URL.
  static const Set<String> aliyunCaptchaAllowedHosts = <String>{
    'o.alicdn.com',
    'g.alicdn.com',
    'aeis.alicdn.com',
    'captcha.alicdn.com',
  };

  static const Set<String> _captchaNavHostSuffixes = <String>{
    'alicdn.com',
    'aliyuncs.com',
    'alibaba.com',
    'zhumavip.com',
  };

  static const Set<String> _playerNavHostSuffixes = <String>{
    'zhumavip.com',
    'zhongheschool.com',
    'qcloud.com',
    'myqcloud.com',
    'vod2.myqcloud.com',
    'cdn.jsdelivr.net',
  };

  static WebViewEnvironment? _windowsEnv;
  static Future<WebViewEnvironment?>? _windowsEnvFuture;
  static bool _checkedRuntime = false;
  static String? _runtimeVersion;

  static bool get isTestEnv =>
      !kIsWeb && Platform.environment.containsKey('FLUTTER_TEST');

  static bool get isAndroid => !kIsWeb && Platform.isAndroid;

  static bool get isWindows => !kIsWeb && Platform.isWindows;

  static bool get isSupportedPlatform =>
      !kIsWeb && (Platform.isAndroid || Platform.isWindows);

  /// Validates an Aliyun Captcha 2.0 script URL received from the server.
  ///
  /// Enforces `https://` scheme, empty userInfo, and a strict host whitelist
  /// (`o.alicdn.com`, `g.alicdn.com`, `aeis.alicdn.com`, `captcha.alicdn.com`).
  /// Any untrusted, malformed, or empty URL falls back to [defaultAliyunCaptchaScriptUrl].
  static String sanitizeAliyunCaptchaScriptUrl(String? rawUrl) {
    final trimmed = rawUrl?.trim();
    if (trimmed == null || trimmed.isEmpty) {
      return defaultAliyunCaptchaScriptUrl;
    }
    final uri = Uri.tryParse(trimmed);
    if (uri == null ||
        uri.scheme.toLowerCase() != 'https' ||
        !uri.hasAuthority ||
        uri.userInfo.isNotEmpty) {
      return defaultAliyunCaptchaScriptUrl;
    }
    final host = uri.host.toLowerCase();
    if (!aliyunCaptchaAllowedHosts.contains(host)) {
      return defaultAliyunCaptchaScriptUrl;
    }
    return uri.toString();
  }

  static bool _hostMatchesSuffixes(String host, Set<String> suffixes) {
    final lower = host.toLowerCase();
    for (final suffix in suffixes) {
      if (lower == suffix || lower.endsWith('.$suffix')) {
        return true;
      }
    }
    return false;
  }

  static bool _isAllowedLoopback(Uri uri, int? loopbackPort) {
    if (loopbackPort == null) return false;
    return uri.scheme.toLowerCase() == 'http' &&
        uri.host == '127.0.0.1' &&
        uri.port == loopbackPort;
  }

  /// Returns whether [uri] is permitted for navigation inside the Aliyun Captcha WebView.
  static bool isAllowedCaptchaNavigation(Uri? uri, {int? loopbackPort}) {
    if (uri == null) return false;
    final raw = uri.toString();
    if (raw == 'about:blank') return true;
    if (_isAllowedLoopback(uri, loopbackPort)) return true;
    if (uri.scheme.toLowerCase() != 'https' || uri.userInfo.isNotEmpty) {
      return false;
    }
    return _hostMatchesSuffixes(uri.host, _captchaNavHostSuffixes);
  }

  /// Returns whether [uri] is permitted for navigation inside the Lesson Player WebView.
  static bool isAllowedPlayerNavigation(Uri? uri, {int? loopbackPort}) {
    if (uri == null) return false;
    final raw = uri.toString();
    if (raw == 'about:blank') return true;
    if (_isAllowedLoopback(uri, loopbackPort)) return true;
    if (uri.scheme.toLowerCase() != 'https' || uri.userInfo.isNotEmpty) {
      return false;
    }
    return _hostMatchesSuffixes(uri.host, _playerNavHostSuffixes);
  }

  /// Ready-to-use `shouldOverrideUrlLoading` policy for Aliyun Captcha WebViews.
  static NavigationActionPolicy captchaNavigationPolicy(
    NavigationAction action, {
    int? loopbackPort,
  }) {
    final webUri = action.request.url;
    final uri = webUri == null ? null : Uri.tryParse(webUri.toString());
    return isAllowedCaptchaNavigation(uri, loopbackPort: loopbackPort)
        ? NavigationActionPolicy.ALLOW
        : NavigationActionPolicy.CANCEL;
  }

  /// Ready-to-use `shouldOverrideUrlLoading` policy for Lesson Player WebViews.
  static NavigationActionPolicy playerNavigationPolicy(
    NavigationAction action, {
    int? loopbackPort,
  }) {
    final webUri = action.request.url;
    final uri = webUri == null ? null : Uri.tryParse(webUri.toString());
    return isAllowedPlayerNavigation(uri, loopbackPort: loopbackPort)
        ? NavigationActionPolicy.ALLOW
        : NavigationActionPolicy.CANCEL;
  }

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
      final dataDir = Directory(
        '${supportDir.path}${Platform.pathSeparator}webview2_data',
      );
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

/// Lightweight token-gated loopback HTTP server (`http://127.0.0.1:<port>/<token>/index.html`)
/// used on Windows WebView2 so HTML payloads load from a standard `127.0.0.1` HTTP origin
/// without exposing signed media credentials on unauthenticated root paths.
class LoopbackHtmlHost {
  LoopbackHtmlHost() : _token = _generateToken();

  final String _token;
  HttpServer? _server;
  Future<HttpServer>? _bindFuture;
  String _html = '';
  int _revision = 0;
  bool _closed = false;

  static String _generateToken() {
    final rng = Random.secure();
    final buf = StringBuffer();
    for (int i = 0; i < 16; i++) {
      buf.write(rng.nextInt(256).toRadixString(16).padLeft(2, '0'));
    }
    return buf.toString();
  }

  int? get port => _server?.port;

  String get currentUrl =>
      'http://127.0.0.1:${_server!.port}/$_token/index.html?v=$_revision';

  Future<HttpServer> _ensureServer() async {
    if (_closed) {
      throw StateError('LoopbackHtmlHost has already been closed');
    }
    final existing = _server;
    if (existing != null) return existing;

    final inFlight = _bindFuture;
    if (inFlight != null) {
      return inFlight;
    }

    final future = HttpServer.bind(InternetAddress.loopbackIPv4, 0).then((server) async {
      if (_closed) {
        await server.close(force: true);
        throw StateError('LoopbackHtmlHost closed during startup');
      }
      _server = server;
      server.listen((request) async {
        try {
          final path = request.uri.path;
          final allowed =
              path == '/$_token/index.html' || path == '/$_token/' || path == '/$_token';
          if (!allowed) {
            request.response.statusCode = HttpStatus.notFound;
            request.response.write('Not Found');
            await request.response.close();
            return;
          }
          request.response.headers
            ..contentType = ContentType('text', 'html', charset: 'utf-8')
            ..set(
              HttpHeaders.cacheControlHeader,
              'no-store, no-cache, must-revalidate',
            );
          request.response.write(_html);
          await request.response.close();
        } catch (_) {
          try {
            await request.response.close();
          } catch (_) {}
        }
      });
      return server;
    });

    _bindFuture = future;
    try {
      return await future;
    } catch (_) {
      if (identical(_bindFuture, future)) {
        _bindFuture = null;
      }
      rethrow;
    }
  }

  /// Binds the loopback server (with concurrency guard) and serves [html]
  /// strictly under the random path token.
  Future<String> serve(String html) async {
    _html = html;
    _revision += 1;
    await _ensureServer();
    return currentUrl;
  }

  Future<void> close() async {
    _closed = true;
    final pendingBind = _bindFuture;
    _bindFuture = null;
    final s = _server;
    _server = null;
    if (s != null) {
      await s.close(force: true);
    } else if (pendingBind != null) {
      try {
        final bound = await pendingBind;
        await bound.close(force: true);
      } catch (_) {}
    }
  }
}
