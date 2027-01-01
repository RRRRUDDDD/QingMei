import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/qingmei_theme.dart';
import '../../core/webview/webview_env.dart';

/// Displays an embedded official Aliyun Captcha 2.0 verification dialog.
///
/// The user manually completes the official Aliyun Captcha 2.0 challenge inside an isolated
/// native WebView (`flutter_inappwebview`: Windows WebView2 / Android WebView), and the official
/// SDK callback returns `captchaVerifyParam` directly back to the SMS login flow (zero bypass).
Future<String?> showAliyunCaptchaDialog(
  BuildContext context, {
  required String region,
  required String sceneId,
  required String prefix,
  String? scriptUrl,
  String? hintMessage,
}) {
  return showDialog<String>(
    context: context,
    barrierDismissible: true,
    builder: (ctx) => _AliyunCaptchaDialog(
      region: region.isEmpty ? 'cn' : region,
      sceneId: sceneId.isEmpty ? '134iaoa7' : sceneId,
      prefix: prefix.isEmpty ? 'tc2dox' : prefix,
      scriptUrl: QingMeiWebViewEnv.sanitizeAliyunCaptchaScriptUrl(scriptUrl),
      hintMessage: hintMessage,
    ),
  );
}

/// Builds the standalone HTML hosting the official Aliyun Captcha 2.0 SDK in `embed` mode.
String buildAliyunCaptchaHtml({
  required String region,
  required String sceneId,
  required String prefix,
  required String scriptUrl,
  required bool isDark,
}) {
  final bg = isDark ? '#161D1C' : '#FFFFFF';
  final fg = isDark ? '#E1ECE9' : '#192221';
  final sub = isDark ? '#9EB3AE' : '#586966';
  final btnBg = isDark ? '#7FD5C7' : '#006A60';
  final btnFg = isDark ? '#003731' : '#FFFFFF';

  final safeRegion = jsonEncode(region);
  final safeSceneId = jsonEncode(sceneId);
  final safePrefix = jsonEncode(prefix);
  final sanitizedScriptUrl =
      QingMeiWebViewEnv.sanitizeAliyunCaptchaScriptUrl(scriptUrl);
  final escapedScriptUrl =
      const HtmlEscape(HtmlEscapeMode.attribute).convert(sanitizedScriptUrl);

  return '''
<!DOCTYPE html>
<html lang="zh-CN">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no" />
  <title>安全验证</title>
  <script>
    window.AliyunCaptchaConfig = {
      region: $safeRegion,
      prefix: $safePrefix
    };
  </script>
  <script
    type="text/javascript"
    src="$escapedScriptUrl"
    onerror="window.__qmCaptchaLoadFailed = true;"
  ></script>
  <style>
    * { box-sizing: border-box; }
    html, body {
      margin: 0;
      padding: 0;
      width: 100%;
      height: 100%;
      overflow-x: hidden;
      background: $bg;
      color: $fg;
      font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", "Microsoft YaHei", sans-serif;
    }
    .wrap {
      min-height: 100%;
      width: 100%;
      display: flex;
      flex-direction: column;
      align-items: center;
      justify-content: center;
      padding: 12px 4px;
      gap: 12px;
    }
    #captcha-element {
      width: 100%;
      min-height: 200px;
      display: flex;
      align-items: center;
      justify-content: center;
    }
    #status {
      font-size: 13px;
      color: $sub;
      text-align: center;
      line-height: 1.5;
    }
    #captcha-submit-btn {
      display: none;
      padding: 10px 24px;
      border: none;
      border-radius: 12px;
      background: $btnBg;
      color: $btnFg;
      font-size: 14px;
      font-weight: 600;
      cursor: pointer;
    }
  </style>
</head>
<body>
  <div class="wrap">
    <div id="status">正在加载验证...</div>
    <div id="captcha-element"></div>
    <button id="captcha-submit-btn" type="button">确认</button>
  </div>
  <script>
    (function () {
      var sent = false;
      function postToNative(payload) {
        try {
          if (window.flutter_inappwebview && typeof window.flutter_inappwebview.callHandler === 'function') {
            window.flutter_inappwebview.callHandler('QingMeiCaptcha', payload);
            return;
          }
        } catch (e) {}
        var text = JSON.stringify(payload);
        try {
          if (window.chrome && window.chrome.webview && window.chrome.webview.postMessage) {
            window.chrome.webview.postMessage(text);
          }
        } catch (e) {}
        try {
          if (window.QingMeiCaptcha && window.QingMeiCaptcha.postMessage) {
            window.QingMeiCaptcha.postMessage(text);
          }
        } catch (e) {}
      }

      function emitVerified(param) {
        if (sent) return;
        var value = typeof param === 'string' ? param : JSON.stringify(param || '');
        if (!value || value === '""' || value === '{}') return;
        sent = true;
        var statusEl = document.getElementById('status');
        if (statusEl) statusEl.textContent = '验证通过，正在发送...';
        postToNative({ type: 'verified', captchaVerifyParam: value });
      }

      function setStatus(text) {
        var statusEl = document.getElementById('status');
        if (statusEl) statusEl.textContent = text;
      }

      function initSdk(retryCount) {
        if (window.__qmCaptchaLoadFailed) {
          setStatus('验证加载失败，请检查网络后刷新');
          postToNative({ type: 'error', message: '验证加载失败，请检查网络' });
          return;
        }
        if (typeof window.initAliyunCaptcha !== 'function') {
          if (retryCount > 40) {
            setStatus('验证加载超时，请刷新重试');
            postToNative({ type: 'error', message: '验证加载超时' });
            return;
          }
          setTimeout(function () { initSdk(retryCount + 1); }, 150);
          return;
        }
        var baseWidth = 320;
        var viewportWidth = document.documentElement.clientWidth || window.innerWidth || 0;
        if (viewportWidth <= 0 && retryCount < 20) {
          setTimeout(function () { initSdk(retryCount + 1); }, 100);
          return;
        }
        var usableWidth = Math.max(200, (viewportWidth || baseWidth) - 8);
        var remScale = usableWidth < baseWidth
          ? Math.max(0.5, Math.floor((usableWidth / baseWidth) * 100) / 100)
          : 1;
        try {
          window.initAliyunCaptcha({
            region: $safeRegion,
            prefix: $safePrefix,
            SceneId: $safeSceneId,
            language: 'cn',
            mode: 'embed',
            element: '#captcha-element',
            button: '#captcha-submit-btn',
            immediate: true,
            slideStyle: {
              width: baseWidth,
              height: 44
            },
            rem: remScale,
            success: function (captchaVerifyParam) {
              emitVerified(captchaVerifyParam);
            },
            captchaVerifyCallback: function (captchaVerifyParam) {
              emitVerified(captchaVerifyParam);
              return { captchaResult: true, bizResult: true };
            },
            onBizResultCallback: function () {},
            fail: function (err) {
              setStatus('验证未通过，请重试');
              postToNative({ type: 'fail', message: String((err && err.msg) || '验证未通过，请重试') });
            },
            getInstance: function (instance) {
              window.__qmCaptchaInstance = instance;
              setStatus('请完成下方验证');
              postToNative({ type: 'ready' });
            }
          });
        } catch (err) {
          setStatus('验证初始化失败：' + String(err));
          postToNative({ type: 'error', message: String(err) });
        }
      }

      initSdk(0);
    })();
  </script>
</body>
</html>
''';
}

class _AliyunCaptchaDialog extends StatefulWidget {
  const _AliyunCaptchaDialog({
    required this.region,
    required this.sceneId,
    required this.prefix,
    required this.scriptUrl,
    this.hintMessage,
  });

  final String region;
  final String sceneId;
  final String prefix;
  final String scriptUrl;
  final String? hintMessage;

  @override
  State<_AliyunCaptchaDialog> createState() => _AliyunCaptchaDialogState();
}

class _AliyunCaptchaDialogState extends State<_AliyunCaptchaDialog> {
  WebViewEnvironment? _windowsEnv;
  LoopbackHtmlHost? _loopbackHost;
  InAppWebViewController? _webController;
  String? _windowsUrl;
  String? _androidHtml;
  int _webViewGeneration = 0;

  bool _initializing = true;
  bool _completed = false;
  bool _showManualFallback = false;
  String? _errorMessage;
  final _manualParamCtrl = TextEditingController();

  bool get _hasMountedWebView =>
      !QingMeiWebViewEnv.isTestEnv &&
      ((QingMeiWebViewEnv.isAndroid && _androidHtml != null) ||
          (QingMeiWebViewEnv.isWindows && _windowsUrl != null));

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _initWebView();
    });
  }

  @override
  void dispose() {
    unawaited(_loopbackHost?.close());
    _loopbackHost = null;
    _webController = null;
    _manualParamCtrl.dispose();
    super.dispose();
  }

  Future<void> _initWebView() async {
    if (!mounted) return;
    setState(() {
      _initializing = true;
      _errorMessage = null;
    });

    if (QingMeiWebViewEnv.isTestEnv) {
      setState(() {
        _initializing = false;
        _showManualFallback = true;
      });
      return;
    }

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final html = buildAliyunCaptchaHtml(
      region: widget.region,
      sceneId: widget.sceneId,
      prefix: widget.prefix,
      scriptUrl: widget.scriptUrl,
      isDark: isDark,
    );

    try {
      if (QingMeiWebViewEnv.isAndroid) {
        final ctrl = _webController;
        if (ctrl != null && _androidHtml != null) {
          try {
            await ctrl.loadData(
              data: html,
              baseUrl: WebUri('https://www.zhumavip.com/'),
            );
            if (mounted) setState(() => _initializing = false);
            return;
          } catch (_) {
            // Fall through to clean WebView remount if controller was invalidated.
            _webController = null;
            _webViewGeneration += 1;
          }
        }
        if (mounted) {
          setState(() {
            _androidHtml = html;
            _initializing = false;
          });
        }
      } else if (QingMeiWebViewEnv.isWindows) {
        final env =
            _windowsEnv ?? await QingMeiWebViewEnv.ensureWindowsEnvironment();
        if (!mounted) return;
        if (env == null) {
          setState(() {
            _initializing = false;
            _errorMessage = '当前系统未检测到 WebView2 运行时，请改用扫码登录或手动填写参数';
            _showManualFallback = true;
          });
          return;
        }
        final host = _loopbackHost ??= LoopbackHtmlHost();
        final url = await host.serve(html);
        if (!mounted) {
          unawaited(host.close());
          if (identical(_loopbackHost, host)) {
            _loopbackHost = null;
          }
          return;
        }
        final ctrl = _webController;
        if (ctrl != null && _windowsUrl != null) {
          try {
            await ctrl.loadUrl(urlRequest: URLRequest(url: WebUri(url)));
            if (mounted) {
              setState(() {
                _windowsUrl = url;
                _initializing = false;
              });
            }
            return;
          } catch (_) {
            _webController = null;
            _webViewGeneration += 1;
          }
        }
        if (mounted) {
          setState(() {
            _windowsEnv = env;
            _windowsUrl = url;
            _initializing = false;
          });
        }
      } else {
        if (mounted) {
          setState(() {
            _initializing = false;
            _errorMessage = '当前平台暂不支持内嵌验证，请改用扫码登录或手动填写参数';
            _showManualFallback = true;
          });
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _initializing = false;
          _errorMessage = '验证窗口初始化失败：$e';
          _showManualFallback = true;
        });
      }
    }
  }

  void _handleBridgeMessage(dynamic raw) {
    if (!mounted || _completed) return;
    try {
      final decoded = raw is String ? jsonDecode(raw) : raw;
      if (decoded is! Map) return;
      final type = decoded['type']?.toString();
      if (type == 'verified') {
        final param = decoded['captchaVerifyParam']?.toString().trim() ?? '';
        if (param.isNotEmpty) {
          _completed = true;
          Navigator.of(context).pop(param);
        }
      } else if (type == 'error') {
        setState(() {
          _errorMessage = decoded['message']?.toString() ?? '验证加载异常';
        });
      }
    } catch (_) {}
  }

  void _submitManualParam() {
    final param = _manualParamCtrl.text.trim();
    if (param.isEmpty) return;
    _completed = true;
    Navigator.of(context).pop(param);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ext = context.qmColors;
    final screenSize = MediaQuery.sizeOf(context);
    final isCompact = screenSize.width < 460;
    final dialogInsetH = isCompact ? 8.0 : 20.0;
    final contentPadH = isCompact ? 14.0 : 20.0;
    final webViewMarginH = isCompact ? 6.0 : 20.0;
    final webViewHeight = (screenSize.height * 0.48).clamp(280.0, 360.0);

    return Dialog(
      backgroundColor: ext.surfacePaper,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: BorderSide(color: ext.borderSubtle),
      ),
      insetPadding: EdgeInsets.symmetric(
        horizontal: dialogInsetH,
        vertical: isCompact ? 16 : 24,
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: SingleChildScrollView(
          padding: EdgeInsets.symmetric(vertical: isCompact ? 16 : 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: EdgeInsets.symmetric(horizontal: contentPadH),
                child: Row(
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: cs.primaryContainer,
                        borderRadius: BorderRadius.circular(11),
                      ),
                      child: Icon(
                        Icons.verified_user_outlined,
                        size: 20,
                        color: cs.onPrimaryContainer,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        '安全验证',
                        style: Theme.of(context)
                            .textTheme
                            .titleMedium
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                    ),
                    IconButton(
                      tooltip: '刷新',
                      onPressed: _initializing ? null : _initWebView,
                      icon: const Icon(Icons.refresh_rounded, size: 20),
                    ),
                    IconButton(
                      tooltip: '关闭',
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close_rounded, size: 20),
                    ),
                  ],
                ),
              ),
              if (widget.hintMessage != null &&
                  widget.hintMessage!.trim().isNotEmpty) ...[
                const SizedBox(height: 10),
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: contentPadH),
                  child: Text(
                    widget.hintMessage!,
                    style: Theme.of(context)
                        .textTheme
                        .bodySmall
                        ?.copyWith(color: cs.onSurfaceVariant),
                  ),
                ),
              ],
              const SizedBox(height: 14),
              Padding(
                padding: EdgeInsets.symmetric(horizontal: webViewMarginH),
                child: Container(
                  height: webViewHeight,
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                    color: ext.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: ext.borderSubtle),
                  ),
                  child: _buildWebViewContent(cs),
                ),
              ),
              if (_errorMessage != null) ...[
                const SizedBox(height: 10),
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: contentPadH),
                  child: Text(
                    _errorMessage!,
                    style: Theme.of(context)
                        .textTheme
                        .bodySmall
                        ?.copyWith(color: cs.error),
                  ),
                ),
              ],
              const SizedBox(height: 10),
              Padding(
                padding: EdgeInsets.symmetric(horizontal: contentPadH),
                child: Row(
                  children: [
                    TextButton.icon(
                      onPressed: () => setState(
                        () => _showManualFallback = !_showManualFallback,
                      ),
                      icon: Icon(
                        _showManualFallback
                            ? Icons.expand_less_rounded
                            : Icons.tune_rounded,
                        size: 16,
                      ),
                      label: Text(
                        _showManualFallback ? '收起' : '手动填写参数',
                      ),
                    ),
                    const Spacer(),
                    TextButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('取消'),
                    ),
                  ],
                ),
              ),
              if (_showManualFallback) ...[
                const SizedBox(height: 6),
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: contentPadH),
                  child: Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _manualParamCtrl,
                          decoration: const InputDecoration(
                            labelText: 'captchaVerifyParam',
                            hintText: '粘贴校验参数',
                            isDense: true,
                          ),
                          onSubmitted: (_) => _submitManualParam(),
                        ),
                      ),
                      const SizedBox(width: 8),
                      FilledButton.tonal(
                        onPressed: _submitManualParam,
                        child: const Text('确定'),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildWebViewContent(ColorScheme cs) {
    if (_hasMountedWebView) {
      return Stack(
        fit: StackFit.expand,
        children: [
          InAppWebView(
            key: ValueKey<int>(_webViewGeneration),
            webViewEnvironment: _windowsEnv,
            initialUrlRequest: _windowsUrl != null
                ? URLRequest(url: WebUri(_windowsUrl!))
                : null,
            initialData: _androidHtml != null
                ? InAppWebViewInitialData(
                    data: _androidHtml!,
                    baseUrl: WebUri('https://www.zhumavip.com/'),
                    mimeType: 'text/html',
                    encoding: 'utf-8',
                  )
                : null,
            initialSettings: InAppWebViewSettings(
              javaScriptEnabled: true,
              transparentBackground: false,
              useHybridComposition: true,
              supportZoom: false,
              useShouldOverrideUrlLoading: true,
            ),
            shouldOverrideUrlLoading: (_, navigationAction) async {
              return QingMeiWebViewEnv.captchaNavigationPolicy(
                navigationAction,
                loopbackPort: _loopbackHost?.port,
              );
            },
            gestureRecognizers: const <Factory<OneSequenceGestureRecognizer>>{
              Factory<EagerGestureRecognizer>(EagerGestureRecognizer.new),
            },
            onWebViewCreated: (controller) {
              _webController = controller;
              controller.addJavaScriptHandler(
                handlerName: 'QingMeiCaptcha',
                callback: (args) {
                  if (args.isNotEmpty) {
                    _handleBridgeMessage(args.first);
                  }
                  return null;
                },
              );
            },
            onReceivedError: (_, request, error) {
              if (request.isForMainFrame == true && mounted && !_completed) {
                setState(() {
                  _errorMessage = '验证页面加载失败（${error.type}）';
                });
              }
            },
          ),
          if (_initializing)
            ColoredBox(
              color: cs.surface.withValues(alpha: 0.78),
              child: const Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CircularProgressIndicator(strokeWidth: 2.5),
                    SizedBox(height: 12),
                    Text('加载中...'),
                  ],
                ),
              ),
            ),
        ],
      );
    }

    if (_initializing) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(strokeWidth: 2.5),
            SizedBox(height: 12),
            Text('加载中...'),
          ],
        ),
      );
    }

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.shield_outlined, size: 40, color: cs.primary),
            const SizedBox(height: 10),
            Text(
              '暂无法加载验证',
              style: Theme.of(context)
                  .textTheme
                  .titleSmall
                  ?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            Text(
              '可改用扫码登录，或在下方手动填写参数',
              textAlign: TextAlign.center,
              style: Theme.of(context)
                  .textTheme
                  .bodySmall
                  ?.copyWith(color: cs.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}
