import 'dart:async';
import 'dart:convert';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:window_manager/window_manager.dart';

import '../../core/models/course_models.dart';
import '../../core/theme/cupertino_theme.dart';
import '../../core/utils/formatters.dart';
import '../../core/webview/webview_env.dart';
import '../../widgets/lesson_player_widget.dart'
    show QingMeiLessonPlayerController, buildLessonPlayerHtml;

/// Pure Apple HIG compliant lesson player wrapping the shared `InAppWebView` + TCPlayer/HTML5 core.
class CupertinoLessonPlayerWidget extends ConsumerStatefulWidget {
  const CupertinoLessonPlayerWidget({
    super.key,
    required this.playInfo,
    this.controller,
    this.onPositionChanged,
    this.compact = false,
  });

  final LessonPlayInfo playInfo;
  final QingMeiLessonPlayerController? controller;
  final ValueChanged<int>? onPositionChanged;
  final bool compact;

  @override
  ConsumerState<CupertinoLessonPlayerWidget> createState() =>
      _CupertinoLessonPlayerWidgetState();
}

class _CupertinoLessonPlayerWidgetState
    extends ConsumerState<CupertinoLessonPlayerWidget> {
  static const _speeds = [0.75, 1.0, 1.25, 1.5, 2.0];

  bool _audioOnly = false;
  double _speed = 1.0;
  bool _isPlaying = false;
  bool _isFullscreen = false;
  bool _preparing = true;
  int _positionSecs = 0;
  int _durationSecs = 0;
  String? _playerError;

  WebViewEnvironment? _windowsEnv;
  LoopbackHtmlHost? _loopbackHost;
  InAppWebViewController? _webController;
  String? _initialWindowsUrl;
  String? _initialAndroidHtml;

  @override
  void initState() {
    super.initState();
    _positionSecs = widget.playInfo.lastPlayPosition;
    _durationSecs = widget.playInfo.durationSecs;
    _bindController();
    _prepareInitialLoad();
  }

  void _bindController() {
    // Allow external AI timestamp & note seek callbacks via public methods.
    widget.controller?.currentPositionSecs = _positionSecs;
  }

  @override
  void didUpdateWidget(covariant CupertinoLessonPlayerWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.playInfo.lessonId != widget.playInfo.lessonId ||
        oldWidget.playInfo.fileId != widget.playInfo.fileId ||
        oldWidget.playInfo.playUrl != widget.playInfo.playUrl) {
      _positionSecs = widget.playInfo.lastPlayPosition;
      _durationSecs = widget.playInfo.durationSecs;
      _playerError = null;
      _reloadCurrentPlayInfo();
    }
  }

  @override
  void dispose() {
    if (_isFullscreen) {
      _restoreSystemAfterFullscreen();
    }
    unawaited(_setWakelock(false));
    unawaited(_loopbackHost?.close());
    _loopbackHost = null;
    _webController = null;
    super.dispose();
  }

  Future<void> _setWakelock(bool enable) async {
    if (QingMeiWebViewEnv.isTestEnv) return;
    try {
      if (enable) {
        await WakelockPlus.enable();
      } else {
        await WakelockPlus.disable();
      }
    } catch (_) {}
  }

  Future<void> _prepareInitialLoad() async {
    if (!widget.playInfo.isPlayable) {
      if (mounted) {
        setState(() {
          _preparing = false;
          _playerError = '暂无可播放的视频源';
        });
      }
      return;
    }

    if (QingMeiWebViewEnv.isTestEnv || !QingMeiWebViewEnv.isSupportedPlatform) {
      if (mounted) setState(() => _preparing = false);
      return;
    }

    final html = buildLessonPlayerHtml(
      widget.playInfo,
      audioOnly: _audioOnly,
      startPositionSecs: _positionSecs,
    );

    try {
      if (QingMeiWebViewEnv.isWindows) {
        final env =
            _windowsEnv ?? await QingMeiWebViewEnv.ensureWindowsEnvironment();
        if (env == null) {
          if (mounted) {
            setState(() {
              _preparing = false;
              _playerError = '未检测到 WebView2 运行时，无法播放课程视频';
            });
          }
          return;
        }
        final host = _loopbackHost ??= LoopbackHtmlHost();
        final url = await host.serve(html);
        if (mounted) {
          setState(() {
            _windowsEnv = env;
            _initialWindowsUrl = url;
            _preparing = false;
          });
        }
      } else if (QingMeiWebViewEnv.isAndroid) {
        if (mounted) {
          setState(() {
            _initialAndroidHtml = html;
            _preparing = false;
          });
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _preparing = false;
          _playerError = '播放器初始化失败：$e';
        });
      }
    }
  }

  Future<void> _reloadCurrentPlayInfo() async {
    if (!widget.playInfo.isPlayable) {
      if (mounted) setState(() => _playerError = '暂无可播放的视频源');
      return;
    }
    if (QingMeiWebViewEnv.isTestEnv || !QingMeiWebViewEnv.isSupportedPlatform) {
      if (mounted) setState(() {});
      return;
    }
    if (_webController == null) {
      setState(() => _preparing = true);
      await _prepareInitialLoad();
      return;
    }

    final html = buildLessonPlayerHtml(
      widget.playInfo,
      audioOnly: _audioOnly,
      startPositionSecs: _positionSecs,
    );

    try {
      if (QingMeiWebViewEnv.isWindows) {
        final host = _loopbackHost ??= LoopbackHtmlHost();
        final url = await host.serve(html);
        await _webController!.loadUrl(urlRequest: URLRequest(url: WebUri(url)));
      } else if (QingMeiWebViewEnv.isAndroid) {
        await _webController!.loadData(
          data: html,
          baseUrl: WebUri('https://www.zhumavip.com/'),
        );
      }
      if (mounted) setState(() {});
    } catch (e) {
      if (mounted) setState(() => _playerError = '切换课时失败：$e');
    }
  }

  void _handlePlayerMessage(dynamic raw) {
    if (!mounted) return;
    try {
      final decoded = raw is String ? jsonDecode(raw) : raw;
      if (decoded is! Map) return;
      final type = decoded['type']?.toString();
      switch (type) {
        case 'timeupdate':
          final pos = (decoded['position'] as num?)?.toInt() ?? _positionSecs;
          final dur = (decoded['duration'] as num?)?.toInt() ?? 0;
          widget.controller?.currentPositionSecs = pos;
          widget.onPositionChanged?.call(pos);
          setState(() {
            _positionSecs = pos;
            if (dur > 0) _durationSecs = dur;
          });
        case 'duration':
          final dur = (decoded['duration'] as num?)?.toInt() ?? 0;
          if (dur > 0) setState(() => _durationSecs = dur);
        case 'playing':
          final playing = decoded['playing'] == true;
          if (playing != _isPlaying) {
            setState(() => _isPlaying = playing);
            unawaited(_setWakelock(playing));
          }
        case 'error':
          final msg = decoded['message']?.toString();
          if (msg != null && msg.isNotEmpty) {
            setState(() => _playerError = '视频播放提示：$msg');
          }
        case 'ready':
          if (_playerError != null) setState(() => _playerError = null);
      }
    } catch (_) {}
  }

  void _onEnterFullscreen() {
    if (_isFullscreen) return;
    _isFullscreen = true;
    if (QingMeiWebViewEnv.isAndroid) {
      unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky));
      unawaited(SystemChrome.setPreferredOrientations(const [
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]));
    } else if (QingMeiWebViewEnv.isWindows) {
      try {
        WindowManager.instance.getCurrent()?.isFullScreen = true;
      } catch (_) {}
    }
    if (mounted) setState(() {});
  }

  void _restoreSystemAfterFullscreen() {
    _isFullscreen = false;
    if (QingMeiWebViewEnv.isAndroid) {
      unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
      unawaited(SystemChrome.setPreferredOrientations(const [
        DeviceOrientation.portraitUp,
        DeviceOrientation.portraitDown,
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]));
    } else if (QingMeiWebViewEnv.isWindows) {
      try {
        WindowManager.instance.getCurrent()?.isFullScreen = false;
      } catch (_) {}
    }
  }

  Future<void> seekTo(int seconds) async {
    final maxSecs = _durationSecs > 0 ? _durationSecs : 86400;
    final target = seconds.clamp(0, maxSecs);
    setState(() => _positionSecs = target);
    widget.controller?.currentPositionSecs = target;
    widget.onPositionChanged?.call(target);
    if (_webController != null) {
      try {
        await _webController!.evaluateJavascript(
          source: 'window.__qmSeek && window.__qmSeek($target);',
        );
      } catch (_) {}
    }
  }

  Future<void> _toggleAudioOnly() async {
    final nextAudio = !_audioOnly;
    setState(() => _audioOnly = nextAudio);
    if (_webController != null) {
      try {
        await _webController!.evaluateJavascript(
          source:
              'window.__qmSwitchAudioMode && window.__qmSwitchAudioMode($nextAudio, $_positionSecs);',
        );
      } catch (_) {}
    }
  }

  Future<void> _pickSpeed() async {
    final picked = await showCupertinoModalPopup<double>(
      context: context,
      builder: (ctx) => CupertinoActionSheet(
        title: const Text('播放倍速'),
        actions: [
          for (final s in _speeds)
            CupertinoActionSheetAction(
              isDefaultAction: (s - _speed).abs() < 0.01,
              onPressed: () => Navigator.of(ctx).pop(s),
              child: Text('${s}x'),
            ),
        ],
        cancelButton: CupertinoActionSheetAction(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('取消'),
        ),
      ),
    );
    if (picked == null) return;
    setState(() => _speed = picked);
    if (_webController != null) {
      try {
        await _webController!.evaluateJavascript(
          source: 'window.__qmSetRate && window.__qmSetRate($picked);',
        );
      } catch (_) {}
    }
  }

  Future<void> _toggleFullscreen() async {
    if (_webController != null) {
      try {
        await _webController!.evaluateJavascript(
          source:
              'window.__qmToggleFullscreen && window.__qmToggleFullscreen();',
        );
      } catch (_) {}
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.qmCupertino;
    final info = widget.playInfo;

    return Container(
      decoration: BoxDecoration(
        color: p.cardBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: p.separator,
          width: QingMeiCupertinoMetrics.hairline,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AspectRatio(
            aspectRatio: 16 / 9,
            child: ColoredBox(
              color: const Color(0xFF0B1110),
              child: _buildStage(p),
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: p.cardBg,
              border: Border(
                top: BorderSide(
                  color: p.separator,
                  width: QingMeiCupertinoMetrics.hairline,
                ),
              ),
            ),
            child: Wrap(
              spacing: 8,
              runSpacing: 6,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CupertinoButton.tinted(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      minimumSize: Size.zero,
                      onPressed: () => seekTo(_positionSecs - 15),
                      child: const Text('-15s', style: TextStyle(fontSize: 12.5)),
                    ),
                    const SizedBox(width: 6),
                    CupertinoButton.tinted(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      minimumSize: Size.zero,
                      onPressed: () => seekTo(_positionSecs + 15),
                      child: const Text('+15s', style: TextStyle(fontSize: 12.5)),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      '${formatDurationSecs(_positionSecs)} / ${formatDurationSecs(_durationSecs)}',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: p.secondaryLabel,
                        fontFeatures: const [FontFeature.tabularFigures()],
                        decoration: TextDecoration.none,
                      ),
                    ),
                  ],
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CupertinoButton.tinted(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      minimumSize: Size.zero,
                      onPressed: _pickSpeed,
                      child: Text(
                        '${_speed}x',
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    if (info.supportsAudioOnly ||
                        (info.audioUrl?.isNotEmpty == true) ||
                        (info.audioPsign?.isNotEmpty == true)) ...[
                      const SizedBox(width: 6),
                      CupertinoButton.tinted(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        minimumSize: Size.zero,
                        onPressed: _toggleAudioOnly,
                        child: Text(
                          _audioOnly ? '视频模式' : '纯音频',
                          style: const TextStyle(fontSize: 12.5),
                        ),
                      ),
                    ],
                    if (!widget.compact) ...[
                      const SizedBox(width: 6),
                      CupertinoButton.tinted(
                        padding: const EdgeInsets.all(6),
                        minimumSize: Size.zero,
                        onPressed: _toggleFullscreen,
                        child: const Icon(
                          CupertinoIcons.fullscreen,
                          size: 15,
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
          if (_playerError != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
              child: Text(
                _playerError!,
                style: TextStyle(
                  fontSize: 12.5,
                  color: p.destructive,
                  decoration: TextDecoration.none,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildStage(QingMeiCupertinoPalette p) {
    if (_preparing) {
      return const Center(
        child: CupertinoActivityIndicator(
          radius: 12,
          color: CupertinoColors.white,
        ),
      );
    }

    if (!QingMeiWebViewEnv.isTestEnv &&
        ((QingMeiWebViewEnv.isWindows && _initialWindowsUrl != null) ||
            (QingMeiWebViewEnv.isAndroid && _initialAndroidHtml != null))) {
      return InAppWebView(
        webViewEnvironment: _windowsEnv,
        initialUrlRequest: _initialWindowsUrl != null
            ? URLRequest(url: WebUri(_initialWindowsUrl!))
            : null,
        initialData: _initialAndroidHtml != null
            ? InAppWebViewInitialData(
                data: _initialAndroidHtml!,
                baseUrl: WebUri('https://www.zhumavip.com/'),
                mimeType: 'text/html',
                encoding: 'utf-8',
              )
            : null,
        initialSettings: InAppWebViewSettings(
          javaScriptEnabled: true,
          mediaPlaybackRequiresUserGesture: false,
          allowsInlineMediaPlayback: true,
          useHybridComposition: true,
        ),
        gestureRecognizers: const <Factory<OneSequenceGestureRecognizer>>{
          Factory<EagerGestureRecognizer>(EagerGestureRecognizer.new),
        },
        onEnterFullscreen: (_) => _onEnterFullscreen(),
        onExitFullscreen: (_) {
          _restoreSystemAfterFullscreen();
          if (mounted) setState(() {});
        },
        onWebViewCreated: (controller) {
          _webController = controller;
          controller.addJavaScriptHandler(
            handlerName: 'QingMeiPlayer',
            callback: (args) {
              if (args.isNotEmpty) _handlePlayerMessage(args.first);
              return null;
            },
          );
        },
      );
    }

    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            CupertinoIcons.play_circle_fill,
            size: 46,
            color: CupertinoColors.white,
          ),
          const SizedBox(height: 8),
          Text(
            widget.playInfo.title.isNotEmpty ? widget.playInfo.title : '课程播放',
            style: const TextStyle(
              fontSize: 13.5,
              color: CupertinoColors.white,
              decoration: TextDecoration.none,
            ),
          ),
        ],
      ),
    );
  }
}
