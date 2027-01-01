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

import '../../core/controllers/controllers.dart';
import '../../core/models/course_models.dart';
import '../../core/state/app_providers.dart';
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
    this.onHeartbeat,
    this.compact = false,
  });

  final LessonPlayInfo playInfo;
  final QingMeiLessonPlayerController? controller;
  final ValueChanged<int>? onPositionChanged;
  final LessonPlaybackHeartbeatCallback? onHeartbeat;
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
  bool _isFullscreen = false;
  bool _preparing = true;
  String? _playerError;

  late final ValueNotifier<({int position, int duration})> _progressNotifier;
  late final LessonHeartbeatManager _heartbeatManager;
  PlayerFullscreenNotifier? _fullscreenNotifier;

  WebViewEnvironment? _windowsEnv;
  LoopbackHtmlHost? _loopbackHost;
  InAppWebViewController? _webController;
  String? _initialWindowsUrl;
  String? _initialAndroidHtml;

  int get _positionSecs => _progressNotifier.value.position;
  int get _durationSecs => _progressNotifier.value.duration;

  void _setProgress({int? position, int? duration}) {
    final cur = _progressNotifier.value;
    final nextPos = position ?? cur.position;
    final nextDur =
        (duration != null && duration > 0) ? duration : cur.duration;
    if (nextPos != cur.position || nextDur != cur.duration) {
      _progressNotifier.value = (position: nextPos, duration: nextDur);
    }
  }

  @override
  void initState() {
    super.initState();
    _fullscreenNotifier = ref.read(playerFullscreenProvider.notifier);
    _progressNotifier = ValueNotifier<({int position, int duration})>((
      position: widget.playInfo.lastPlayPosition,
      duration: widget.playInfo.durationSecs,
    ));
    _heartbeatManager = LessonHeartbeatManager(
      onHeartbeat: widget.onHeartbeat,
      initialPositionSecs: widget.playInfo.lastPlayPosition,
      initialDurationSecs: widget.playInfo.durationSecs,
    );
    _bindController(widget.controller);
    _prepareInitialLoad();
  }

  void _bindController(QingMeiLessonPlayerController? controller) {
    controller?.currentPositionSecs = _positionSecs;
    controller?.attach(onSeek: seekTo, onPause: pause);
  }

  @override
  void didUpdateWidget(covariant CupertinoLessonPlayerWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    _heartbeatManager.onHeartbeat = widget.onHeartbeat;
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller?.detach(onSeek: seekTo, onPause: pause);
      _bindController(widget.controller);
    }
    if (oldWidget.playInfo.lessonId != widget.playInfo.lessonId ||
        oldWidget.playInfo.fileId != widget.playInfo.fileId ||
        oldWidget.playInfo.playUrl != widget.playInfo.playUrl) {
      _heartbeatManager.switchLesson(
        nextPositionSecs: widget.playInfo.lastPlayPosition,
        nextDurationSecs: widget.playInfo.durationSecs,
        previousCallback: oldWidget.onHeartbeat,
      );
      _setProgress(
        position: widget.playInfo.lastPlayPosition,
        duration: widget.playInfo.durationSecs,
      );
      widget.controller?.currentPositionSecs = widget.playInfo.lastPlayPosition;
      _audioOnly = false;
      _speed = 1.0;
      _playerError = null;
      unawaited(_setWakelock(false));
      _reloadCurrentPlayInfo();
    }
  }

  @override
  void dispose() {
    _heartbeatManager.dispose();
    widget.controller?.detach(onSeek: seekTo, onPause: pause);
    if (_isFullscreen) {
      _restoreSystemAfterFullscreen(fromDispose: true);
    }
    unawaited(_setWakelock(false));
    unawaited(_loopbackHost?.close());
    _loopbackHost = null;
    _webController = null;
    _progressNotifier.dispose();
    super.dispose();
  }

  Future<void> _setWakelock(bool enable) async {
    if (QingMeiWebViewEnv.isTestEnv || !QingMeiWebViewEnv.isSupportedPlatform) {
      return;
    }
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
        if (!mounted) return;
        if (env == null) {
          setState(() {
            _preparing = false;
            _playerError = '未检测到 WebView2 运行时，无法播放课程视频';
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
        setState(() {
          _windowsEnv = env;
          _initialWindowsUrl = url;
          _preparing = false;
        });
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
        if (!mounted) {
          unawaited(host.close());
          if (identical(_loopbackHost, host)) {
            _loopbackHost = null;
          }
          return;
        }
        await _webController?.loadUrl(urlRequest: URLRequest(url: WebUri(url)));
      } else if (QingMeiWebViewEnv.isAndroid) {
        await _webController?.loadData(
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
          _heartbeatManager.onTimeUpdate(
            positionSecs: pos,
            durationSecs: dur > 0 ? dur : null,
          );
          _setProgress(position: pos, duration: dur > 0 ? dur : null);
        case 'duration':
          final dur = (decoded['duration'] as num?)?.toInt() ?? 0;
          if (dur > 0) {
            _heartbeatManager.onDurationChanged(dur);
            _setProgress(duration: dur);
          }
        case 'ratechange':
          final rate = (decoded['rate'] as num?)?.toDouble();
          if (rate != null && rate > 0) {
            _heartbeatManager.onRateChanged(rate);
            if ((rate - _speed).abs() >= 0.01) {
              setState(() => _speed = rate);
            }
          }
        case 'playing':
          final playing = decoded['playing'] == true;
          if (playing != _heartbeatManager.isPlaying) {
            unawaited(_setWakelock(playing));
            _heartbeatManager.onPlayingChanged(playing);
          }
        case 'ended':
          final pos = (decoded['position'] as num?)?.toInt() ?? _positionSecs;
          final dur = (decoded['duration'] as num?)?.toInt() ?? _durationSecs;
          _setProgress(position: pos, duration: dur > 0 ? dur : null);
          unawaited(_setWakelock(false));
          _heartbeatManager.onEnded(
            positionSecs: pos,
            durationSecs: dur > 0 ? dur : null,
          );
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
      unawaited(
          SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky));
      unawaited(SystemChrome.setPreferredOrientations(const [
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]));
    } else if (QingMeiWebViewEnv.isWindows) {
      if (!widget.compact) {
        _fullscreenNotifier?.setFullscreen(true);
      }
      try {
        WindowManager.instance.getCurrent()?.isFullScreen = true;
      } catch (_) {}
    }
    if (mounted) setState(() {});
  }

  void _restoreSystemAfterFullscreen({required bool fromDispose}) {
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
      if (!widget.compact) {
        final notifier = _fullscreenNotifier;
        if (notifier == null) return;
        if (fromDispose) {
          Future.microtask(() {
            try {
              notifier.setFullscreen(false);
            } catch (_) {}
          });
        } else {
          notifier.setFullscreen(false);
        }
      }
    }
  }

  Future<void> seekTo(int seconds) async {
    if (!mounted) return;
    final maxSecs = _durationSecs > 0 ? _durationSecs : 86400;
    final target = seconds.clamp(0, maxSecs);
    _setProgress(position: target);
    _heartbeatManager.onTimeUpdate(positionSecs: target);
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

  Future<void> pause() async {
    if (_webController != null) {
      try {
        await _webController!.evaluateJavascript(
          source: 'window.__qmPause && window.__qmPause();',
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
    if (picked == null || !mounted) return;
    setState(() => _speed = picked);
    _heartbeatManager.onRateChanged(picked);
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
    final desktopFullscreen =
        !widget.compact && QingMeiWebViewEnv.isWindows && _isFullscreen;

    final stage = ColoredBox(
      color: const Color(0xFF0B1110),
      child: _buildStage(p),
    );

    if (desktopFullscreen) {
      return SizedBox.expand(child: stage);
    }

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
            child: stage,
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
                ValueListenableBuilder<({int position, int duration})>(
                  valueListenable: _progressNotifier,
                  builder: (context, progress, _) => Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CupertinoButton.tinted(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        minimumSize: Size.zero,
                        onPressed: () => seekTo(progress.position - 15),
                        child: const Text('-15s',
                            style: TextStyle(fontSize: 12.5)),
                      ),
                      const SizedBox(width: 6),
                      CupertinoButton.tinted(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        minimumSize: Size.zero,
                        onPressed: () => seekTo(progress.position + 15),
                        child: const Text('+15s',
                            style: TextStyle(fontSize: 12.5)),
                      ),
                      const SizedBox(width: 10),
                      Text(
                        '${formatDurationSecs(progress.position)} / ${formatDurationSecs(progress.duration)}',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: p.secondaryLabel,
                          fontFeatures: const [FontFeature.tabularFigures()],
                          decoration: TextDecoration.none,
                        ),
                      ),
                    ],
                  ),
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
          useShouldOverrideUrlLoading: true,
        ),
        shouldOverrideUrlLoading: (_, action) async =>
            QingMeiWebViewEnv.playerNavigationPolicy(
          action,
          loopbackPort: _loopbackHost?.port,
        ),
        gestureRecognizers: const <Factory<OneSequenceGestureRecognizer>>{
          Factory<EagerGestureRecognizer>(EagerGestureRecognizer.new),
        },
        onEnterFullscreen: (_) => _onEnterFullscreen(),
        onExitFullscreen: (_) {
          _restoreSystemAfterFullscreen(fromDispose: false);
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
