import 'dart:async';
import 'dart:convert';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../../core/theme/cupertino_theme.dart';
import '../../core/webview/webview_env.dart';
import '../../features/auth/aliyun_captcha_dialog.dart'
    show buildAliyunCaptchaHtml;

/// Pure Apple HIG Aliyun Captcha 2.0 modal dialog using `CupertinoPopupSurface`.
Future<String?> showCupertinoAliyunCaptchaDialog(
  BuildContext context, {
  required String region,
  required String sceneId,
  required String prefix,
  String? scriptUrl,
  String? hintMessage,
}) {
  return showCupertinoDialog<String>(
    context: context,
    barrierDismissible: true,
    builder: (ctx) => _CupertinoAliyunCaptchaDialog(
      region: region.isEmpty ? 'cn' : region,
      sceneId: sceneId.isEmpty ? '134iaoa7' : sceneId,
      prefix: prefix.isEmpty ? 'tc2dox' : prefix,
      scriptUrl: QingMeiWebViewEnv.sanitizeAliyunCaptchaScriptUrl(scriptUrl),
      hintMessage: hintMessage,
    ),
  );
}

class _CupertinoAliyunCaptchaDialog extends StatefulWidget {
  const _CupertinoAliyunCaptchaDialog({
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
  State<_CupertinoAliyunCaptchaDialog> createState() =>
      _CupertinoAliyunCaptchaDialogState();
}

class _CupertinoAliyunCaptchaDialogState
    extends State<_CupertinoAliyunCaptchaDialog> {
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

    final isDark = context.qmCupertino.isDark;
    final safeScriptUrl =
        QingMeiWebViewEnv.sanitizeAliyunCaptchaScriptUrl(widget.scriptUrl);
    final html = buildAliyunCaptchaHtml(
      region: widget.region,
      sceneId: widget.sceneId,
      prefix: widget.prefix,
      scriptUrl: safeScriptUrl,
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
    final p = context.qmCupertino;
    final screenSize = MediaQuery.sizeOf(context);
    final isCompact = screenSize.width < 460;
    final padH = isCompact ? 14.0 : 20.0;
    final webViewHeight = (screenSize.height * 0.46).clamp(270.0, 350.0);

    return Center(
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: isCompact ? 10 : 24,
          vertical: 16,
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: CupertinoPopupSurface(
              isSurfacePainted: true,
              child: Container(
                decoration: BoxDecoration(
                  color: p.cardBg,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: p.separator,
                    width: QingMeiCupertinoMetrics.hairline,
                  ),
                ),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: EdgeInsets.symmetric(horizontal: padH),
                        child: Row(
                          children: [
                            Container(
                              width: 32,
                              height: 32,
                              decoration: BoxDecoration(
                                color: p.accentTint,
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Icon(
                                CupertinoIcons.checkmark_shield_fill,
                                size: 18,
                                color: p.accent,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                '安全验证',
                                style: TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w600,
                                  color: p.label,
                                  decoration: TextDecoration.none,
                                ),
                              ),
                            ),
                            CupertinoButton(
                              padding: const EdgeInsets.all(4),
                              minimumSize: const Size(30, 30),
                              onPressed: _initializing ? null : _initWebView,
                              child: Icon(
                                CupertinoIcons.refresh,
                                size: 18,
                                color: p.accent,
                              ),
                            ),
                            CupertinoButton(
                              padding: const EdgeInsets.all(4),
                              minimumSize: const Size(30, 30),
                              onPressed: () => Navigator.of(context).pop(),
                              child: Icon(
                                CupertinoIcons.xmark_circle_fill,
                                size: 22,
                                color: p.tertiaryLabel,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (widget.hintMessage != null &&
                          widget.hintMessage!.trim().isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Padding(
                          padding: EdgeInsets.symmetric(horizontal: padH),
                          child: Text(
                            widget.hintMessage!,
                            style: TextStyle(
                              fontSize: 12.5,
                              color: p.secondaryLabel,
                              decoration: TextDecoration.none,
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(height: 12),
                      Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: isCompact ? 8 : padH,
                        ),
                        child: Container(
                          height: webViewHeight,
                          clipBehavior: Clip.antiAlias,
                          decoration: BoxDecoration(
                            color: p.groupedBg,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: p.separator,
                              width: QingMeiCupertinoMetrics.hairline,
                            ),
                          ),
                          child: _buildWebViewContent(p),
                        ),
                      ),
                      if (_errorMessage != null) ...[
                        const SizedBox(height: 8),
                        Padding(
                          padding: EdgeInsets.symmetric(horizontal: padH),
                          child: Text(
                            _errorMessage!,
                            style: TextStyle(
                              fontSize: 12.5,
                              color: p.destructive,
                              decoration: TextDecoration.none,
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(height: 8),
                      Padding(
                        padding: EdgeInsets.symmetric(horizontal: padH),
                        child: Row(
                          children: [
                            CupertinoButton(
                              padding: EdgeInsets.zero,
                              minimumSize: Size.zero,
                              onPressed: () => setState(
                                () => _showManualFallback = !_showManualFallback,
                              ),
                              child: Text(
                                _showManualFallback ? '收起手动参数' : '手动填写参数',
                                style: const TextStyle(fontSize: 13.5),
                              ),
                            ),
                            const Spacer(),
                            CupertinoButton(
                              padding: EdgeInsets.zero,
                              minimumSize: Size.zero,
                              onPressed: () => Navigator.of(context).pop(),
                              child: Text(
                                '取消',
                                style: TextStyle(
                                  fontSize: 14,
                                  color: p.secondaryLabel,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (_showManualFallback) ...[
                        const SizedBox(height: 8),
                        Padding(
                          padding: EdgeInsets.symmetric(horizontal: padH),
                          child: Row(
                            children: [
                              Expanded(
                                child: CupertinoTextField(
                                  controller: _manualParamCtrl,
                                  placeholder: '粘贴 captchaVerifyParam',
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 8,
                                  ),
                                  onSubmitted: (_) => _submitManualParam(),
                                ),
                              ),
                              const SizedBox(width: 8),
                              CupertinoButton.filled(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 8,
                                ),
                                minimumSize: Size.zero,
                                onPressed: _submitManualParam,
                                child: const Text(
                                  '确定',
                                  style: TextStyle(fontSize: 13.5),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildWebViewContent(QingMeiCupertinoPalette p) {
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
            shouldOverrideUrlLoading: (_, action) async =>
                QingMeiWebViewEnv.captchaNavigationPolicy(
              action,
              loopbackPort: _loopbackHost?.port,
            ),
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
              color: p.groupedBg.withValues(alpha: 0.72),
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const CupertinoActivityIndicator(radius: 11),
                    const SizedBox(height: 10),
                    Text(
                      '刷新中...',
                      style: TextStyle(
                        fontSize: 13,
                        color: p.secondaryLabel,
                        decoration: TextDecoration.none,
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      );
    }

    if (_initializing) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CupertinoActivityIndicator(radius: 11),
            const SizedBox(height: 10),
            Text(
              '加载中...',
              style: TextStyle(
                fontSize: 13,
                color: p.secondaryLabel,
                decoration: TextDecoration.none,
              ),
            ),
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
            Icon(CupertinoIcons.shield_fill, size: 36, color: p.accent),
            const SizedBox(height: 10),
            Text(
              '暂无法加载验证',
              style: TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.w600,
                color: p.label,
                decoration: TextDecoration.none,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              '可改用扫码登录，或在下方手动填写参数',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12.5,
                color: p.secondaryLabel,
                decoration: TextDecoration.none,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
