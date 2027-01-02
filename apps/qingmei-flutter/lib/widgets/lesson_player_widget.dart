import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:window_manager/window_manager.dart';

import '../core/controllers/controllers.dart';
import '../core/models/course_models.dart';
import '../core/player/player.dart';
import '../core/state/app_providers.dart';
import '../core/theme/qingmei_theme.dart';
import '../core/utils/formatters.dart';

export '../core/player/player.dart' show QingMeiLessonPlayerController;

typedef LessonHeartbeatCallback = LessonPlaybackHeartbeatCallback;

const Color _kStageFill = Color(0xFF0B1110);
const Color _kJadeAccent = Color(0xFF7FD5C7);
const Color _kJadeDeep = Color(0xFF006A60);

bool get _isFlutterTestEnv =>
    !kIsWeb && Platform.environment.containsKey('FLUTTER_TEST');

bool get _isWindowsPlatform => !kIsWeb && Platform.isWindows;

bool get _isAndroidPlatform => !kIsWeb && Platform.isAndroid;

bool get _isDesktopPlatform =>
    !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);

@immutable
class _StageOsdPayload {
  const _StageOsdPayload({
    required this.icon,
    required this.label,
    this.progressFraction,
  });

  final IconData icon;
  final String label;

  /// Optional `0.0..1.0` meter bar rendered inside the OSD pill (e.g. volume).
  final double? progressFraction;
}

@immutable
class _GestureScrubPreview {
  const _GestureScrubPreview({
    required this.targetSecs,
    required this.deltaSecs,
  });

  final int targetSecs;
  final int deltaSecs;
}

/// Native `media_kit` (`libmpv`) Material 3 lesson & teacher-video player:
/// - Hardware-accelerated video decoding (`Video(..., controls: NoVideoControls)`)
///   with headless `FLUTTER_TEST` fallback stage and compliant watermarks.
/// - Auto-hiding in-stage HUD with drag-preview scrub bar (buffered + played track,
///   zero stream-echo jitter), desktop volume controls, multi-bitrate quality &
///   speed popups (`0.5x..2.0x`), touch gestures (single-tap HUD, double-tap
///   play/±15s, horizontal scrub preview, right-side vertical volume drag,
///   long-press `2.0x` boost), mouse wheel volume, and scoped keyboard shortcuts.
/// - Crisp Material 3 outer study toolbar (`!compact`) and zero-reload fullscreen
///   preserving the exact same [LessonMediaKitSession] instance.
class LessonPlayerWidget extends ConsumerStatefulWidget {
  const LessonPlayerWidget({
    super.key,
    required this.playInfo,
    this.controller,
    this.onPositionChanged,
    this.onInsertTimestamp,
    this.onHeartbeat,
    this.compact = false,
  });

  final LessonPlayInfo playInfo;
  final QingMeiLessonPlayerController? controller;
  final ValueChanged<int>? onPositionChanged;
  final VoidCallback? onInsertTimestamp;
  final LessonHeartbeatCallback? onHeartbeat;

  /// When `true` (e.g. inside the teacher-video explanation modal), hides the
  /// outer study toolbar and opens fullscreen in a root overlay route instead
  /// of mutating the app-shell `playerFullscreenProvider`.
  final bool compact;

  @override
  ConsumerState<LessonPlayerWidget> createState() => _LessonPlayerWidgetState();
}

class _LessonPlayerWidgetState extends ConsumerState<LessonPlayerWidget> {
  static const Duration _kHudAutoHideDelay = Duration(seconds: 3);
  static const Duration _kOsdDisplayDuration = Duration(milliseconds: 950);

  late final LessonMediaKitSession _session;
  late final FocusNode _focusNode;
  PlayerFullscreenNotifier? _fullscreenNotifier;

  final ValueNotifier<bool> _hudVisibleNotifier = ValueNotifier<bool>(true);
  final ValueNotifier<_StageOsdPayload?> _osdNotifier =
      ValueNotifier<_StageOsdPayload?>(null);
  final ValueNotifier<_GestureScrubPreview?> _gestureScrubNotifier =
      ValueNotifier<_GestureScrubPreview?>(null);
  final ValueNotifier<int?> _sliderPreviewSecsNotifier =
      ValueNotifier<int?>(null);

  Timer? _hudAutoHideTimer;
  Timer? _osdTimer;

  bool _isFullscreen = false;
  bool _isCompactFullscreenRouteOpen = false;
  Route<void>? _compactFullscreenRoute;

  bool _hoveringControls = false;
  int _openPopupCount = 0;

  Offset? _lastDoubleTapLocalPos;
  int _gestureScrubStartSecs = 0;
  double _gestureScrubAccumDx = 0.0;

  bool _isVolumeDragging = false;
  double _volumeDragStart = 100.0;
  double _volumeDragAccumDy = 0.0;

  @override
  void initState() {
    super.initState();
    _fullscreenNotifier = ref.read(playerFullscreenProvider.notifier);
    _focusNode = FocusNode(debugLabel: 'QingMeiLessonPlayerStage');
    _session = LessonMediaKitSession(
      playInfo: widget.playInfo,
      controller: widget.controller,
      onPositionChanged: widget.onPositionChanged,
      onHeartbeat: widget.onHeartbeat,
    );
    _session.playingNotifier.addListener(_onPlaybackOrErrorStateChanged);
    _session.errorNotifier.addListener(_onPlaybackOrErrorStateChanged);
  }

  @override
  void didUpdateWidget(covariant LessonPlayerWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    _session.onHeartbeat = widget.onHeartbeat;
    _session.onPositionChanged = widget.onPositionChanged;
    if (oldWidget.controller != widget.controller) {
      _session.bindController(widget.controller);
    }
    if (!LessonMediaKitSession.isSameMediaSource(
      oldWidget.playInfo,
      widget.playInfo,
    )) {
      _clearTransientInteractionState();
      unawaited(
        _session.switchPlayInfo(
          widget.playInfo,
          previousHeartbeatCallback: oldWidget.onHeartbeat,
        ),
      );
    }
  }

  @override
  void dispose() {
    _hudAutoHideTimer?.cancel();
    _hudAutoHideTimer = null;
    _osdTimer?.cancel();
    _osdTimer = null;

    _session.playingNotifier.removeListener(_onPlaybackOrErrorStateChanged);
    _session.errorNotifier.removeListener(_onPlaybackOrErrorStateChanged);

    if (_isFullscreen || _isCompactFullscreenRouteOpen) {
      _restoreSystemAfterFullscreen(fromDispose: true);
    }

    _session.dispose();
    _hudVisibleNotifier.dispose();
    _osdNotifier.dispose();
    _gestureScrubNotifier.dispose();
    _sliderPreviewSecsNotifier.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _clearTransientInteractionState() {
    _gestureScrubNotifier.value = null;
    _sliderPreviewSecsNotifier.value = null;
    _isVolumeDragging = false;
    _osdTimer?.cancel();
    _osdNotifier.value = null;
    _revealHud();
  }

  bool get _shouldPinHudOpen =>
      !_session.playingNotifier.value ||
      _session.errorNotifier.value != null ||
      _hoveringControls ||
      _openPopupCount > 0 ||
      _gestureScrubNotifier.value != null ||
      _sliderPreviewSecsNotifier.value != null;

  void _onPlaybackOrErrorStateChanged() {
    if (!mounted || _session.isDisposed) return;
    if (_shouldPinHudOpen) {
      _hudAutoHideTimer?.cancel();
      if (!_hudVisibleNotifier.value) {
        _hudVisibleNotifier.value = true;
      }
    } else {
      _scheduleHudAutoHide();
    }
  }

  void _revealHud() {
    if (!mounted || _session.isDisposed) return;
    if (!_hudVisibleNotifier.value) {
      _hudVisibleNotifier.value = true;
    }
    _scheduleHudAutoHide();
  }

  void _toggleHudVisibility() {
    if (!mounted || _session.isDisposed) return;
    if (_hudVisibleNotifier.value && !_shouldPinHudOpen) {
      _hudAutoHideTimer?.cancel();
      _hudVisibleNotifier.value = false;
    } else {
      _revealHud();
    }
  }

  void _scheduleHudAutoHide() {
    _hudAutoHideTimer?.cancel();
    if (_shouldPinHudOpen) return;
    _hudAutoHideTimer = Timer(_kHudAutoHideDelay, () {
      if (!mounted || _session.isDisposed || _shouldPinHudOpen) return;
      _hudVisibleNotifier.value = false;
    });
  }

  void _setHoveringControls(bool hovering) {
    if (_hoveringControls == hovering) return;
    _hoveringControls = hovering;
    if (hovering) {
      _hudAutoHideTimer?.cancel();
      if (!_hudVisibleNotifier.value) {
        _hudVisibleNotifier.value = true;
      }
    } else {
      _scheduleHudAutoHide();
    }
  }

  void _onPopupMenuOpened() {
    _openPopupCount += 1;
    _hudAutoHideTimer?.cancel();
    if (!_hudVisibleNotifier.value) {
      _hudVisibleNotifier.value = true;
    }
  }

  void _onPopupMenuClosed() {
    _openPopupCount = (_openPopupCount - 1).clamp(0, 16);
    _scheduleHudAutoHide();
  }

  void _showOsd(
    IconData icon,
    String label, {
    double? progressFraction,
  }) {
    if (!mounted || _session.isDisposed) return;
    _osdTimer?.cancel();
    _osdNotifier.value = _StageOsdPayload(
      icon: icon,
      label: label,
      progressFraction: progressFraction,
    );
    _osdTimer = Timer(_kOsdDisplayDuration, () {
      if (!mounted || _session.isDisposed) return;
      _osdNotifier.value = null;
    });
  }

  static IconData _volumeIconFor(double volume, bool muted) {
    if (muted || volume <= 0.5) return Icons.volume_off_rounded;
    if (volume < 50.0) return Icons.volume_down_rounded;
    return Icons.volume_up_rounded;
  }

  void _adjustVolumeWithOsd(double delta) {
    final base =
        _session.mutedNotifier.value ? 0.0 : _session.volumeNotifier.value;
    final next = (base + delta).clamp(0.0, 100.0);
    unawaited(_session.setVolume(next));
    final pct = next.round();
    _showOsd(
      _volumeIconFor(next, pct == 0),
      pct == 0 ? '静音' : '音量 $pct%',
      progressFraction: next / 100.0,
    );
  }

  void _toggleMuteWithOsd() {
    final willMute = !_session.mutedNotifier.value;
    unawaited(_session.setMuted(willMute));
    final vol = willMute ? 0.0 : _session.volumeNotifier.value;
    _showOsd(
      _volumeIconFor(vol, willMute),
      willMute ? '已静音' : '音量 ${vol.round()}%',
      progressFraction: willMute ? 0.0 : (vol / 100.0).clamp(0.0, 1.0),
    );
  }

  void _seekRelativeWithOsd(int deltaSecs) {
    unawaited(_session.seekBy(deltaSecs));
    _showOsd(
      deltaSecs >= 0 ? Icons.fast_forward_rounded : Icons.fast_rewind_rounded,
      deltaSecs >= 0 ? '快进 $deltaSecs 秒' : '快退 ${deltaSecs.abs()} 秒',
    );
    _revealHud();
  }

  void _togglePlayWithOsd() {
    final willPlay = !_session.playingNotifier.value;
    unawaited(_session.togglePlay());
    _showOsd(
      willPlay ? Icons.play_arrow_rounded : Icons.pause_rounded,
      willPlay ? '继续播放' : '已暂停',
    );
    _revealHud();
  }

  bool _isEditableTextFocused() {
    final primary = FocusManager.instance.primaryFocus;
    final ctx = primary?.context;
    if (ctx == null) return false;
    if (ctx.widget is EditableText) return true;
    var insideEditable = false;
    ctx.visitAncestorElements((element) {
      if (element.widget is EditableText) {
        insideEditable = true;
        return false;
      }
      return true;
    });
    return insideEditable;
  }

  void _requestStageFocus() {
    if (!mounted) return;
    if (!_focusNode.hasFocus) {
      _focusNode.requestFocus();
    }
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (_isEditableTextFocused()) {
      return KeyEventResult.ignored;
    }
    final hw = HardwareKeyboard.instance;
    if (hw.isControlPressed || hw.isAltPressed || hw.isMetaPressed) {
      return KeyEventResult.ignored;
    }

    final isDown = event is KeyDownEvent;
    final isRepeat = event is KeyRepeatEvent;
    if (!isDown && !isRepeat) {
      return KeyEventResult.ignored;
    }

    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.space && isDown) {
      _togglePlayWithOsd();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      _seekRelativeWithOsd(-15);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      _seekRelativeWithOsd(15);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      _adjustVolumeWithOsd(10);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      _adjustVolumeWithOsd(-10);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyM && isDown) {
      _toggleMuteWithOsd();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyF && isDown) {
      _toggleFullscreen();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape && isDown && _isFullscreen) {
      _exitFullscreen();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _applyPlatformEnterFullscreen() {
    if (_isFlutterTestEnv) return;
    if (_isAndroidPlatform) {
      unawaited(
        SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky),
      );
      unawaited(
        SystemChrome.setPreferredOrientations(const <DeviceOrientation>[
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ]),
      );
    } else if (_isWindowsPlatform) {
      try {
        WindowManager.instance.getCurrent()?.isFullScreen = true;
      } catch (_) {}
    }
  }

  void _applyPlatformExitFullscreen() {
    if (_isFlutterTestEnv) return;
    if (_isAndroidPlatform) {
      unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
      unawaited(
        SystemChrome.setPreferredOrientations(const <DeviceOrientation>[
          DeviceOrientation.portraitUp,
          DeviceOrientation.portraitDown,
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ]),
      );
    } else if (_isWindowsPlatform) {
      try {
        WindowManager.instance.getCurrent()?.isFullScreen = false;
      } catch (_) {}
    }
  }

  void _toggleFullscreen() {
    if (_isFullscreen) {
      _exitFullscreen();
    } else {
      _enterFullscreen();
    }
  }

  void _enterFullscreen() {
    if (_isFullscreen) return;
    _isFullscreen = true;
    _applyPlatformEnterFullscreen();

    if (widget.compact) {
      _pushCompactFullscreenRoute();
    } else {
      _fullscreenNotifier?.setFullscreen(true);
    }

    _revealHud();
    if (mounted) {
      setState(() {});
    }
  }

  void _exitFullscreen() {
    if (!_isFullscreen) return;
    if (widget.compact && _isCompactFullscreenRouteOpen) {
      final route = _compactFullscreenRoute;
      if (route != null && route.isActive) {
        Navigator.of(context, rootNavigator: true).pop();
        return;
      }
    }
    _restoreSystemAfterFullscreen(fromDispose: false);
    _revealHud();
    if (mounted) {
      setState(() {});
    }
  }

  void _pushCompactFullscreenRoute() {
    if (_isCompactFullscreenRouteOpen || !mounted) return;
    _isCompactFullscreenRouteOpen = true;
    final route = PageRouteBuilder<void>(
      opaque: true,
      barrierColor: _kStageFill,
      transitionDuration: Duration.zero,
      reverseTransitionDuration: Duration.zero,
      pageBuilder: (routeCtx, animation, secondaryAnimation) {
        return Scaffold(
          backgroundColor: _kStageFill,
          body: SafeArea(
            top: false,
            bottom: false,
            child: SizedBox.expand(
              child: Builder(
                builder: (innerCtx) => _buildInteractiveStage(
                  innerCtx,
                  Theme.of(innerCtx).colorScheme,
                  inFullscreenViewport: true,
                ),
              ),
            ),
          ),
        );
      },
    );
    _compactFullscreenRoute = route;
    Navigator.of(context, rootNavigator: true).push(route).whenComplete(() {
      _compactFullscreenRoute = null;
      _isCompactFullscreenRouteOpen = false;
      if (_isFullscreen) {
        _restoreSystemAfterFullscreen(fromDispose: !mounted);
        if (mounted) {
          setState(() {});
        }
      }
    });
  }

  void _restoreSystemAfterFullscreen({required bool fromDispose}) {
    _isFullscreen = false;
    _applyPlatformExitFullscreen();

    if (widget.compact) {
      final route = _compactFullscreenRoute;
      _compactFullscreenRoute = null;
      _isCompactFullscreenRouteOpen = false;
      if (fromDispose && route != null && route.isActive) {
        final nav = route.navigator;
        if (nav != null) {
          Future.microtask(() {
            try {
              if (route.isActive) {
                nav.removeRoute(route);
              }
            } catch (_) {}
          });
        }
      }
      return;
    }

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

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ext = context.qmColors;
    final info = widget.playInfo;

    if (!widget.compact && _isFullscreen) {
      return LayoutBuilder(
        builder: (context, constraints) {
          final stage = _buildInteractiveStage(
            context,
            cs,
            inFullscreenViewport: true,
          );
          if (constraints.hasBoundedHeight) {
            return ColoredBox(
              color: _kStageFill,
              child: SizedBox.expand(child: stage),
            );
          }
          return ColoredBox(
            color: _kStageFill,
            child: AspectRatio(aspectRatio: 16 / 9, child: stage),
          );
        },
      );
    }

    final inlineStage = (widget.compact && _isCompactFullscreenRouteOpen)
        ? _buildCompactFullscreenPlaceholder()
        : _buildInteractiveStage(
            context,
            cs,
            inFullscreenViewport: false,
          );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        ClipRRect(
          borderRadius: BorderRadius.circular(widget.compact ? 14 : 20),
          child: AspectRatio(
            aspectRatio: 16 / 9,
            child: inlineStage,
          ),
        ),
        if (!widget.compact) ...<Widget>[
          const SizedBox(height: 10),
          _buildOuterStudyToolbar(context, cs, ext, info),
        ],
      ],
    );
  }

  Widget _buildCompactFullscreenPlaceholder() {
    return ColoredBox(
      color: _kStageFill,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const Icon(
              Icons.fullscreen_rounded,
              size: 36,
              color: _kJadeAccent,
            ),
            const SizedBox(height: 8),
            const Text(
              '正在全屏播放中',
              style: TextStyle(
                color: Colors.white70,
                fontSize: 13,
                fontWeight: FontWeight.w500,
              ),
            ),
            const SizedBox(height: 10),
            TextButton.icon(
              onPressed: _exitFullscreen,
              icon: const Icon(Icons.fullscreen_exit_rounded, size: 16),
              label: const Text('返回窗口播放'),
              style: TextButton.styleFrom(foregroundColor: _kJadeAccent),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildInteractiveStage(
    BuildContext context,
    ColorScheme cs, {
    required bool inFullscreenViewport,
  }) {
    final info = widget.playInfo;
    final videoController = _session.videoController;

    return Focus(
      focusNode: _focusNode,
      onKeyEvent: _handleKeyEvent,
      child: Listener(
        onPointerSignal: (signal) {
          if (signal is PointerScrollEvent) {
            final dy = signal.scrollDelta.dy;
            if (dy.abs() > 0.1) {
              _adjustVolumeWithOsd(dy < 0 ? 5.0 : -5.0);
              _revealHud();
            }
          }
        },
        child: ValueListenableBuilder<bool>(
          valueListenable: _hudVisibleNotifier,
          builder: (context, hudVisible, stageChild) {
            return ValueListenableBuilder<bool>(
              valueListenable: _session.playingNotifier,
              builder: (context, isPlaying, _) {
                final hideCursor =
                    inFullscreenViewport && !hudVisible && isPlaying;
                return MouseRegion(
                  cursor:
                      hideCursor ? SystemMouseCursors.none : MouseCursor.defer,
                  onHover: (_) => _revealHud(),
                  child: stageChild,
                );
              },
            );
          },
          child: LayoutBuilder(
            builder: (context, constraints) {
              final stageWidth =
                  constraints.maxWidth > 0 ? constraints.maxWidth : 640.0;
              final stageHeight =
                  constraints.maxHeight > 0 ? constraints.maxHeight : 360.0;

              return ColoredBox(
                color: _kStageFill,
                child: Stack(
                  fit: StackFit.expand,
                  children: <Widget>[
                    // 1. Hardware-accelerated media_kit Video (strictly NoVideoControls)
                    //    or clean headless fallback stage under FLUTTER_TEST.
                    if (videoController != null)
                      Video(
                        controller: videoController,
                        controls: NoVideoControls,
                        fill: _kStageFill,
                      )
                    else
                      _buildHeadlessFallbackStage(info, cs),

                    // 2. Pure-audio visual cover card when audioOnly is active.
                    _buildAudioOnlyCoverLayer(info),

                    // 3. Compliant self & drifting watermarks (IgnorePointer).
                    LessonWatermarkOverlay(playInfo: info),

                    // 4. Full-stage touch & mouse gesture surface.
                    _buildStageGestureSurface(
                      stageWidth: stageWidth,
                      stageHeight: stageHeight,
                    ),

                    // 5. Center buffering / preparing spinner.
                    _buildBufferingCenterLayer(),

                    // 6. Top speed-boost ("2.0x 倍速播放中") & center gesture OSD pills.
                    _buildSpeedBoostTopPill(),
                    _buildCenterGestureOsdLayer(),

                    // 7. Auto-hiding top & bottom HUD chrome.
                    _buildAutoHidingHudChrome(
                      context,
                      info: info,
                      stageWidth: stageWidth,
                      inFullscreenViewport: inFullscreenViewport,
                    ),

                    // 8. Error overlay card with one-tap retry (highest priority).
                    _buildErrorCenterLayer(),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildHeadlessFallbackStage(LessonPlayInfo info, ColorScheme cs) {
    return ValueListenableBuilder<String?>(
      valueListenable: _session.errorNotifier,
      builder: (context, error, _) {
        if (error != null) {
          return const SizedBox.shrink();
        }
        return ValueListenableBuilder<bool>(
          valueListenable: _session.audioOnlyNotifier,
          builder: (context, audioOnly, _) {
            if (audioOnly) {
              return const SizedBox.shrink();
            }
            return DecoratedBox(
              decoration: const BoxDecoration(
                gradient: RadialGradient(
                  center: Alignment(0.0, -0.15),
                  radius: 0.95,
                  colors: <Color>[
                    Color(0xFF132623),
                    _kStageFill,
                  ],
                ),
              ),
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Container(
                        width: 58,
                        height: 58,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: _kJadeAccent.withValues(alpha: 0.14),
                          border: Border.all(
                            color: _kJadeAccent.withValues(alpha: 0.36),
                          ),
                        ),
                        child: ValueListenableBuilder<bool>(
                          valueListenable: _session.playingNotifier,
                          builder: (context, playing, _) => Icon(
                            playing
                                ? Icons.graphic_eq_rounded
                                : Icons.play_arrow_rounded,
                            size: 32,
                            color: _kJadeAccent,
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        info.title.isEmpty ? '课时视频已就绪' : info.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Color(0xFFEAF4F2),
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildAudioOnlyCoverLayer(LessonPlayInfo info) {
    return ValueListenableBuilder<bool>(
      valueListenable: _session.audioOnlyNotifier,
      builder: (context, audioOnly, _) {
        if (!audioOnly) return const SizedBox.shrink();
        return ValueListenableBuilder<String?>(
          valueListenable: _session.errorNotifier,
          builder: (context, error, _) {
            if (error != null) return const SizedBox.shrink();
            return IgnorePointer(
              child: DecoratedBox(
                decoration: const BoxDecoration(
                  gradient: RadialGradient(
                    center: Alignment.center,
                    radius: 0.88,
                    colors: <Color>[
                      Color(0xFF0E3530),
                      _kStageFill,
                    ],
                  ),
                ),
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(24, 16, 24, 48),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Container(
                          width: 68,
                          height: 68,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: _kJadeAccent.withValues(alpha: 0.16),
                            border: Border.all(
                              color: _kJadeAccent.withValues(alpha: 0.38),
                              width: 1.2,
                            ),
                          ),
                          child: const Icon(
                            Icons.headphones_rounded,
                            size: 32,
                            color: _kJadeAccent,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          info.title.isEmpty ? '纯音频播放' : info.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: Color(0xFFEAF4F2),
                            fontSize: 14.5,
                            fontWeight: FontWeight.w600,
                            height: 1.35,
                          ),
                        ),
                        const SizedBox(height: 8),
                        ValueListenableBuilder<bool>(
                          valueListenable: _session.playingNotifier,
                          builder: (context, playing, _) {
                            return Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 11,
                                vertical: 4.5,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.34),
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(
                                  color: _kJadeAccent.withValues(alpha: 0.24),
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: <Widget>[
                                  Icon(
                                    playing
                                        ? Icons.equalizer_rounded
                                        : Icons.pause_circle_outline_rounded,
                                    size: 14,
                                    color: _kJadeAccent,
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    playing
                                        ? '纯音频模式 · 零视频解码省流播放中'
                                        : '纯音频模式 · 已暂停',
                                    style: const TextStyle(
                                      color: Color(0xFFBBD6D1),
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildStageGestureSurface({
    required double stageWidth,
    required double stageHeight,
  }) {
    return Positioned.fill(
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: () {
          _requestStageFocus();
          _toggleHudVisibility();
        },
        onDoubleTapDown: (details) {
          _lastDoubleTapLocalPos = details.localPosition;
        },
        onDoubleTap: () {
          _requestStageFocus();
          final dx = _lastDoubleTapLocalPos?.dx ?? (stageWidth / 2);
          if (dx < stageWidth / 3) {
            _seekRelativeWithOsd(-15);
          } else if (dx > (stageWidth * 2) / 3) {
            _seekRelativeWithOsd(15);
          } else {
            _togglePlayWithOsd();
          }
        },
        onHorizontalDragStart: (_) {
          _requestStageFocus();
          _gestureScrubStartSecs = _session.positionSecs;
          _gestureScrubAccumDx = 0.0;
          _gestureScrubNotifier.value = _GestureScrubPreview(
            targetSecs: _gestureScrubStartSecs,
            deltaSecs: 0,
          );
          _hudAutoHideTimer?.cancel();
          if (!_hudVisibleNotifier.value) {
            _hudVisibleNotifier.value = true;
          }
        },
        onHorizontalDragUpdate: (details) {
          if (_gestureScrubNotifier.value == null) return;
          _gestureScrubAccumDx += details.delta.dx;
          final durSecs = _session.durationSecs;
          final spanSecs = durSecs > 0 ? durSecs.clamp(60, 240) : 120;
          final rawDelta =
              ((_gestureScrubAccumDx / stageWidth) * spanSecs).round();
          final maxSecs = durSecs > 0 ? durSecs : 86400;
          final targetSecs =
              (_gestureScrubStartSecs + rawDelta).clamp(0, maxSecs);
          _gestureScrubNotifier.value = _GestureScrubPreview(
            targetSecs: targetSecs,
            deltaSecs: targetSecs - _gestureScrubStartSecs,
          );
        },
        onHorizontalDragEnd: (_) {
          final preview = _gestureScrubNotifier.value;
          _gestureScrubNotifier.value = null;
          if (preview != null) {
            unawaited(_session.seekTo(preview.targetSecs));
          }
          _scheduleHudAutoHide();
        },
        onHorizontalDragCancel: () {
          _gestureScrubNotifier.value = null;
          _scheduleHudAutoHide();
        },
        onVerticalDragStart: (details) {
          // Right half of the stage controls player volume vertically.
          if (details.localPosition.dx >= stageWidth * 0.5) {
            _requestStageFocus();
            _isVolumeDragging = true;
            _volumeDragStart = _session.mutedNotifier.value
                ? 0.0
                : _session.volumeNotifier.value;
            _volumeDragAccumDy = 0.0;
          } else {
            _isVolumeDragging = false;
          }
        },
        onVerticalDragUpdate: (details) {
          if (!_isVolumeDragging) return;
          _volumeDragAccumDy -= details.delta.dy;
          final effectiveHeight =
              (stageHeight * 0.72).clamp(90.0, 520.0);
          final nextVol = (_volumeDragStart +
                  (_volumeDragAccumDy / effectiveHeight) * 100.0)
              .clamp(0.0, 100.0);
          unawaited(_session.setVolume(nextVol));
          final pct = nextVol.round();
          _showOsd(
            _volumeIconFor(nextVol, pct == 0),
            pct == 0 ? '静音' : '音量 $pct%',
            progressFraction: nextVol / 100.0,
          );
        },
        onVerticalDragEnd: (_) {
          _isVolumeDragging = false;
        },
        onVerticalDragCancel: () {
          _isVolumeDragging = false;
        },
        onLongPressStart: (_) {
          if (_session.playingNotifier.value &&
              _session.errorNotifier.value == null) {
            unawaited(_session.startSpeedBoost(2.0));
          }
        },
        onLongPressEnd: (_) {
          if (_session.speedBoostingNotifier.value) {
            unawaited(_session.endSpeedBoost());
          }
        },
        onLongPressCancel: () {
          if (_session.speedBoostingNotifier.value) {
            unawaited(_session.endSpeedBoost());
          }
        },
      ),
    );
  }

  Widget _buildBufferingCenterLayer() {
    return ValueListenableBuilder<String?>(
      valueListenable: _session.errorNotifier,
      builder: (context, error, _) {
        if (error != null) return const SizedBox.shrink();
        return ValueListenableBuilder<bool>(
          valueListenable: _session.preparingNotifier,
          builder: (context, isPreparing, _) {
            return ValueListenableBuilder<bool>(
              valueListenable: _session.bufferingNotifier,
              builder: (context, isBuffering, _) {
                if (!isPreparing && !isBuffering) {
                  return const SizedBox.shrink();
                }
                return IgnorePointer(
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 12,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xCC0D1514),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.10),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2.2,
                              color: _kJadeAccent,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Text(
                            isPreparing ? '正在解析课程流...' : '缓冲中...',
                            style: const TextStyle(
                              color: Color(0xFFEAF4F2),
                              fontSize: 12.5,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            );
          },
        );
      },
    );
  }

  Widget _buildSpeedBoostTopPill() {
    return ValueListenableBuilder<bool>(
      valueListenable: _session.speedBoostingNotifier,
      builder: (context, boosting, _) {
        if (!boosting) return const SizedBox.shrink();
        return IgnorePointer(
          child: Align(
            alignment: Alignment.topCenter,
            child: Padding(
              padding: const EdgeInsets.only(top: 14),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xDE0D1716),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: _kJadeAccent.withValues(alpha: 0.45),
                  ),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Icon(
                      Icons.fast_forward_rounded,
                      size: 16,
                      color: _kJadeAccent,
                    ),
                    SizedBox(width: 6),
                    Text(
                      '2.0x 倍速播放中',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildCenterGestureOsdLayer() {
    return IgnorePointer(
      child: Center(
        child: ValueListenableBuilder<_GestureScrubPreview?>(
          valueListenable: _gestureScrubNotifier,
          builder: (context, scrubPreview, _) {
            if (scrubPreview != null) {
              final durSecs = _session.durationSecs;
              final sign = scrubPreview.deltaSecs >= 0 ? '+' : '';
              final durPart =
                  durSecs > 0 ? ' / ${formatDurationSecs(durSecs)}' : '';
              return _buildOsdCard(
                icon: scrubPreview.deltaSecs >= 0
                    ? Icons.fast_forward_rounded
                    : Icons.fast_rewind_rounded,
                label:
                    '${formatDurationSecs(scrubPreview.targetSecs)}$durPart ($sign${scrubPreview.deltaSecs}s)',
              );
            }

            return ValueListenableBuilder<_StageOsdPayload?>(
              valueListenable: _osdNotifier,
              builder: (context, osd, _) {
                if (osd == null) return const SizedBox.shrink();
                return _buildOsdCard(
                  icon: osd.icon,
                  label: osd.label,
                  progressFraction: osd.progressFraction,
                );
              },
            );
          },
        ),
      ),
    );
  }

  Widget _buildOsdCard({
    required IconData icon,
    required String label,
    double? progressFraction,
  }) {
    return Container(
      constraints: const BoxConstraints(minWidth: 118, maxWidth: 260),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
      decoration: BoxDecoration(
        color: const Color(0xDF0E1615),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(icon, size: 18, color: _kJadeAccent),
              const SizedBox(width: 7),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
          if (progressFraction != null) ...<Widget>[
            const SizedBox(height: 7),
            SizedBox(
              width: 104,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(99),
                child: LinearProgressIndicator(
                  minHeight: 3.5,
                  value: progressFraction.clamp(0.0, 1.0),
                  backgroundColor: Colors.white24,
                  valueColor:
                      const AlwaysStoppedAnimation<Color>(_kJadeAccent),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildErrorCenterLayer() {
    return ValueListenableBuilder<String?>(
      valueListenable: _session.errorNotifier,
      builder: (context, error, _) {
        if (error == null) return const SizedBox.shrink();
        return ColoredBox(
          color: const Color(0xD90B1110),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 360),
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    const Icon(
                      Icons.error_outline_rounded,
                      size: 36,
                      color: Color(0xFFFFB4AB),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      error,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Color(0xFFEAF4F2),
                        fontSize: 13,
                        height: 1.4,
                      ),
                    ),
                    const SizedBox(height: 14),
                    FilledButton.tonalIcon(
                      onPressed: () => unawaited(_session.retry()),
                      icon: const Icon(Icons.refresh_rounded, size: 16),
                      label: const Text('重试'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildAutoHidingHudChrome(
    BuildContext context, {
    required LessonPlayInfo info,
    required double stageWidth,
    required bool inFullscreenViewport,
  }) {
    return ValueListenableBuilder<String?>(
      valueListenable: _session.errorNotifier,
      builder: (context, error, _) {
        if (error != null) return const SizedBox.shrink();
        return ValueListenableBuilder<bool>(
          valueListenable: _hudVisibleNotifier,
          builder: (context, hudVisible, child) {
            return IgnorePointer(
              ignoring: !hudVisible,
              child: AnimatedOpacity(
                opacity: hudVisible ? 1.0 : 0.0,
                duration: const Duration(milliseconds: 200),
                curve: Curves.easeOutCubic,
                child: child,
              ),
            );
          },
          child: Stack(
            fit: StackFit.expand,
            children: <Widget>[
              if (inFullscreenViewport && info.title.isNotEmpty)
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: MouseRegion(
                    onEnter: (_) => _setHoveringControls(true),
                    onExit: (_) => _setHoveringControls(false),
                    child: DecoratedBox(
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: <Color>[
                            Color(0xCC060A0A),
                            Color(0x00060A0A),
                          ],
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(12, 10, 16, 18),
                        child: Row(
                          children: <Widget>[
                            IconButton(
                              onPressed: _exitFullscreen,
                              icon: const Icon(
                                Icons.arrow_back_rounded,
                                color: Colors.white,
                                size: 20,
                              ),
                              visualDensity: VisualDensity.compact,
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                info.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: MouseRegion(
                  onEnter: (_) => _setHoveringControls(true),
                  onExit: (_) => _setHoveringControls(false),
                  child: DecoratedBox(
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: <Color>[
                          Color(0x00060A0A),
                          Color(0xB8060A0A),
                          Color(0xEB060A0A),
                        ],
                      ),
                    ),
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(
                        stageWidth < 380 ? 8 : 12,
                        14,
                        stageWidth < 380 ? 8 : 12,
                        6,
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          _LessonScrubSlider(
                            session: _session,
                            gestureScrubNotifier: _gestureScrubNotifier,
                            sliderPreviewSecsNotifier:
                                _sliderPreviewSecsNotifier,
                            onScrubActiveChanged: (active) {
                              if (active) {
                                _requestStageFocus();
                                _hudAutoHideTimer?.cancel();
                              } else {
                                _scheduleHudAutoHide();
                              }
                            },
                          ),
                          _buildBottomHudControlsRow(
                            context,
                            stageWidth: stageWidth,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildBottomHudControlsRow(
    BuildContext context, {
    required double stageWidth,
  }) {
    final showDesktopVolumeSlider = _isDesktopPlatform && stageWidth >= 460;
    final showCompactAudioBtn = widget.compact && stageWidth >= 380;

    return Row(
      children: <Widget>[
        // Play / Pause button
        ValueListenableBuilder<bool>(
          valueListenable: _session.playingNotifier,
          builder: (context, playing, _) {
            return SizedBox(
              width: 34,
              height: 34,
              child: IconButton(
                padding: EdgeInsets.zero,
                visualDensity: VisualDensity.compact,
                onPressed: () {
                  _requestStageFocus();
                  unawaited(_session.togglePlay());
                  _revealHud();
                },
                icon: Icon(
                  playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                  color: Colors.white,
                  size: 23,
                ),
              ),
            );
          },
        ),
        const SizedBox(width: 4),

        // Live / preview position & duration (split Text nodes avoid colliding
        // with outer toolbar's combined 'mm:ss / mm:ss' finder).
        _buildHudTimeReadout(),

        const Spacer(),

        // Mute button + optional desktop volume slider (0..100%)
        ValueListenableBuilder<bool>(
          valueListenable: _session.mutedNotifier,
          builder: (context, muted, _) {
            return ValueListenableBuilder<double>(
              valueListenable: _session.volumeNotifier,
              builder: (context, volume, _) {
                final effectiveVol = muted ? 0.0 : volume.clamp(0.0, 100.0);
                return Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    SizedBox(
                      width: 32,
                      height: 32,
                      child: IconButton(
                        padding: EdgeInsets.zero,
                        visualDensity: VisualDensity.compact,
                        onPressed: () {
                          _requestStageFocus();
                          _toggleMuteWithOsd();
                        },
                        icon: Icon(
                          _volumeIconFor(volume, muted),
                          color: Colors.white,
                          size: 19,
                        ),
                      ),
                    ),
                    if (showDesktopVolumeSlider)
                      SizedBox(
                        width: 78,
                        height: 28,
                        child: SliderTheme(
                          data: SliderTheme.of(context).copyWith(
                            trackHeight: 2.8,
                            activeTrackColor: _kJadeAccent,
                            inactiveTrackColor: Colors.white24,
                            thumbColor: Colors.white,
                            overlayColor: _kJadeAccent.withValues(alpha: 0.18),
                            thumbShape: const RoundSliderThumbShape(
                              enabledThumbRadius: 5.0,
                            ),
                            overlayShape: const RoundSliderOverlayShape(
                              overlayRadius: 11.0,
                            ),
                          ),
                          child: Slider(
                            value: effectiveVol,
                            min: 0.0,
                            max: 100.0,
                            onChanged: (val) {
                              unawaited(_session.setVolume(val));
                              _revealHud();
                            },
                          ),
                        ),
                      ),
                  ],
                );
              },
            );
          },
        ),

        // Pure-audio quick button when in compact modal mode
        if (showCompactAudioBtn)
          ValueListenableBuilder<bool>(
            valueListenable: _session.audioOnlyNotifier,
            builder: (context, audioOnly, _) {
              return SizedBox(
                width: 32,
                height: 32,
                child: IconButton(
                  padding: EdgeInsets.zero,
                  visualDensity: VisualDensity.compact,
                  onPressed: () => unawaited(_session.toggleAudioOnly()),
                  icon: Icon(
                    audioOnly
                        ? Icons.headphones_rounded
                        : Icons.headphones_outlined,
                    color: audioOnly ? _kJadeAccent : Colors.white70,
                    size: 18,
                  ),
                ),
              );
            },
          ),

        // Quality selector popup (shown when qualities.length > 1)
        _buildHudQualityPopup(),

        // Speed selector popup (0.5x..2.0x)
        _buildHudSpeedPopup(),

        // Fullscreen toggle button
        SizedBox(
          width: 34,
          height: 34,
          child: IconButton(
            padding: EdgeInsets.zero,
            visualDensity: VisualDensity.compact,
            tooltip: _isFullscreen
                ? '退出全屏'
                : (widget.compact ? '全屏播放' : '画面全屏'),
            onPressed: () {
              _requestStageFocus();
              _toggleFullscreen();
            },
            icon: Icon(
              _isFullscreen
                  ? Icons.fullscreen_exit_rounded
                  : Icons.fullscreen_rounded,
              color: Colors.white,
              size: 21,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildHudTimeReadout() {
    return ValueListenableBuilder<_GestureScrubPreview?>(
      valueListenable: _gestureScrubNotifier,
      builder: (context, gesturePreview, _) {
        return ValueListenableBuilder<int?>(
          valueListenable: _sliderPreviewSecsNotifier,
          builder: (context, sliderPreviewSecs, _) {
            return ValueListenableBuilder<LessonPlaybackProgress>(
              valueListenable: _session.progressNotifier,
              builder: (context, progress, _) {
                final displayPosSecs = gesturePreview?.targetSecs ??
                    sliderPreviewSecs ??
                    progress.positionSecs;
                return Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      formatDurationSecs(displayPosSecs),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        fontFeatures: <FontFeature>[
                          FontFeature.tabularFigures(),
                        ],
                      ),
                    ),
                    const Text(
                      ' / ',
                      style: TextStyle(
                        color: Colors.white54,
                        fontSize: 11.5,
                      ),
                    ),
                    Text(
                      formatDurationSecs(progress.durationSecs),
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w500,
                        fontFeatures: <FontFeature>[
                          FontFeature.tabularFigures(),
                        ],
                      ),
                    ),
                  ],
                );
              },
            );
          },
        );
      },
    );
  }

  Widget _buildHudQualityPopup() {
    return ValueListenableBuilder<List<LessonStreamQuality>>(
      valueListenable: _session.qualitiesNotifier,
      builder: (context, qualities, _) {
        if (qualities.length <= 1) return const SizedBox.shrink();
        return ValueListenableBuilder<LessonStreamQuality?>(
          valueListenable: _session.activeQualityNotifier,
          builder: (context, active, _) {
            final label = active?.shortLabel ?? '清晰度';
            return PopupMenuButton<LessonStreamQuality>(
              tooltip: '',
              onOpened: _onPopupMenuOpened,
              onCanceled: _onPopupMenuClosed,
              onSelected: (selected) {
                _onPopupMenuClosed();
                unawaited(_session.selectQuality(selected));
              },
              color: const Color(0xF2161F1E),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(color: Colors.white.withValues(alpha: 0.12)),
              ),
              itemBuilder: (context) => qualities
                  .map(
                    (q) => PopupMenuItem<LessonStreamQuality>(
                      value: q,
                      height: 36,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Icon(
                            Icons.check_rounded,
                            size: 16,
                            color: q == active
                                ? _kJadeAccent
                                : Colors.transparent,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            q.label,
                            style: TextStyle(
                              color: q == active ? _kJadeAccent : Colors.white,
                              fontSize: 12.5,
                              fontWeight: q == active
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                  .toList(),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                child: Text(
                  label,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildHudSpeedPopup() {
    return ValueListenableBuilder<double>(
      valueListenable: _session.speedNotifier,
      builder: (context, speed, _) {
        final isNormal = (speed - 1.0).abs() < 0.01;
        final label = isNormal ? '倍速' : formatPlaybackSpeed(speed);
        return PopupMenuButton<double>(
          tooltip: '',
          onOpened: _onPopupMenuOpened,
          onCanceled: _onPopupMenuClosed,
          onSelected: (rate) {
            _onPopupMenuClosed();
            unawaited(_session.setSpeed(rate));
          },
          color: const Color(0xF2161F1E),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: Colors.white.withValues(alpha: 0.12)),
          ),
          itemBuilder: (context) => kLessonPlaybackSpeeds
              .map(
                (rate) {
                  final selected = (rate - speed).abs() < 0.01;
                  return PopupMenuItem<double>(
                    value: rate,
                    height: 34,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Icon(
                          Icons.check_rounded,
                          size: 16,
                          color: selected ? _kJadeAccent : Colors.transparent,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          formatPlaybackSpeed(rate),
                          style: TextStyle(
                            color: selected ? _kJadeAccent : Colors.white,
                            fontSize: 12.5,
                            fontWeight:
                                selected ? FontWeight.w700 : FontWeight.w500,
                            fontFeatures: const <FontFeature>[
                              FontFeature.tabularFigures(),
                            ],
                          ),
                        ),
                      ],
                    ),
                  );
                },
              )
              .toList(),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            child: Text(
              label,
              style: TextStyle(
                color: isNormal ? Colors.white : _kJadeAccent,
                fontSize: 12,
                fontWeight: FontWeight.w600,
                fontFeatures: const <FontFeature>[
                  FontFeature.tabularFigures(),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildOuterStudyToolbar(
    BuildContext context,
    ColorScheme cs,
    QingMeiColors ext,
    LessonPlayInfo info,
  ) {
    final canToggleAudio = info.isPlayable || _session.supportsAudioOnly;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: ext.surfaceContainerLow,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: ext.borderSubtle),
      ),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        runSpacing: 8,
        children: <Widget>[
          Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              IconButton.filledTonal(
                tooltip: '后退 15 秒',
                visualDensity: VisualDensity.compact,
                onPressed: () => unawaited(_session.seekBy(-15)),
                icon: const Icon(Icons.fast_rewind_rounded, size: 19),
              ),
              const SizedBox(width: 6),
              IconButton.filledTonal(
                tooltip: '快进 15 秒',
                visualDensity: VisualDensity.compact,
                onPressed: () => unawaited(_session.seekBy(15)),
                icon: const Icon(Icons.fast_forward_rounded, size: 19),
              ),
              const SizedBox(width: 10),
              ValueListenableBuilder<LessonPlaybackProgress>(
                valueListenable: _session.progressNotifier,
                builder: (context, progress, _) => Text(
                  '${formatDurationSecs(progress.positionSecs)} / ${formatDurationSecs(progress.durationSecs)}',
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        fontFeatures: const <FontFeature>[
                          FontFeature.tabularFigures(),
                        ],
                        fontWeight: FontWeight.w600,
                      ),
                ),
              ),
            ],
          ),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              if (widget.onInsertTimestamp != null)
                ActionChip(
                  avatar: const Icon(Icons.more_time_rounded, size: 16),
                  label: const Text('记时间戳'),
                  tooltip: '插入时间点到笔记',
                  visualDensity: VisualDensity.compact,
                  onPressed: widget.onInsertTimestamp,
                ),
              _buildToolbarSpeedBadge(context, cs, ext),
              _buildToolbarQualityBadge(context, cs, ext),
              if (canToggleAudio)
                ValueListenableBuilder<bool>(
                  valueListenable: _session.audioOnlyNotifier,
                  builder: (context, audioOnly, _) => FilterChip(
                    selected: audioOnly,
                    avatar: Icon(
                      audioOnly
                          ? Icons.headphones_rounded
                          : Icons.videocam_rounded,
                      size: 16,
                    ),
                    label: Text(audioOnly ? '纯音频中' : '纯音频'),
                    tooltip: audioOnly ? '切换至视频模式' : '开启零解码纯音频模式',
                    onSelected: (_) => unawaited(_session.toggleAudioOnly()),
                    visualDensity: VisualDensity.compact,
                  ),
                ),
              IconButton.outlined(
                tooltip: _isFullscreen ? '退出全屏' : '全屏播放',
                visualDensity: VisualDensity.compact,
                onPressed: _toggleFullscreen,
                icon: Icon(
                  _isFullscreen
                      ? Icons.fullscreen_exit_rounded
                      : Icons.fullscreen_rounded,
                  size: 19,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildToolbarSpeedBadge(
    BuildContext context,
    ColorScheme cs,
    QingMeiColors ext,
  ) {
    return ValueListenableBuilder<double>(
      valueListenable: _session.speedNotifier,
      builder: (context, speed, _) {
        final active = (speed - 1.0).abs() >= 0.01;
        return PopupMenuButton<double>(
          tooltip: '切换播放倍速',
          onSelected: (rate) => unawaited(_session.setSpeed(rate)),
          itemBuilder: (context) => kLessonPlaybackSpeeds
              .map(
                (rate) => CheckedPopupMenuItem<double>(
                  value: rate,
                  checked: (rate - speed).abs() < 0.01,
                  child: Text(
                    formatPlaybackSpeed(rate),
                    style: const TextStyle(
                      fontFeatures: <FontFeature>[
                        FontFeature.tabularFigures(),
                      ],
                    ),
                  ),
                ),
              )
              .toList(),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5.5),
            decoration: BoxDecoration(
              color: active ? cs.primaryContainer : ext.surfaceContainer,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: active ? cs.primary.withValues(alpha: 0.35) : ext.borderSubtle,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(
                  Icons.speed_rounded,
                  size: 15,
                  color: active ? cs.onPrimaryContainer : cs.onSurfaceVariant,
                ),
                const SizedBox(width: 4),
                Text(
                  formatPlaybackSpeed(speed),
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: active ? cs.onPrimaryContainer : cs.onSurface,
                    fontFeatures: const <FontFeature>[
                      FontFeature.tabularFigures(),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildToolbarQualityBadge(
    BuildContext context,
    ColorScheme cs,
    QingMeiColors ext,
  ) {
    return ValueListenableBuilder<List<LessonStreamQuality>>(
      valueListenable: _session.qualitiesNotifier,
      builder: (context, qualities, _) {
        if (qualities.length <= 1) return const SizedBox.shrink();
        return ValueListenableBuilder<LessonStreamQuality?>(
          valueListenable: _session.activeQualityNotifier,
          builder: (context, active, _) {
            final label = active?.shortLabel ?? '清晰度';
            return PopupMenuButton<LessonStreamQuality>(
              tooltip: '切换视频清晰度',
              onSelected: (q) => unawaited(_session.selectQuality(q)),
              itemBuilder: (context) => qualities
                  .map(
                    (q) => CheckedPopupMenuItem<LessonStreamQuality>(
                      value: q,
                      checked: q == active,
                      child: Text(q.label),
                    ),
                  )
                  .toList(),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 5.5),
                decoration: BoxDecoration(
                  color: ext.surfaceContainer,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: ext.borderSubtle),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Icon(
                      Icons.hd_outlined,
                      size: 15,
                      color: cs.onSurfaceVariant,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      label,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: cs.onSurface,
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }
}

/// Isolated 60fps scrub slider with buffered track and drag-preview locking so
/// live `libmpv` position ticks never cause thumb jitter while scrubbing.
class _LessonScrubSlider extends StatefulWidget {
  const _LessonScrubSlider({
    required this.session,
    required this.gestureScrubNotifier,
    required this.sliderPreviewSecsNotifier,
    required this.onScrubActiveChanged,
  });

  final LessonMediaKitSession session;
  final ValueNotifier<_GestureScrubPreview?> gestureScrubNotifier;
  final ValueNotifier<int?> sliderPreviewSecsNotifier;
  final ValueChanged<bool> onScrubActiveChanged;

  @override
  State<_LessonScrubSlider> createState() => _LessonScrubSliderState();
}

class _LessonScrubSliderState extends State<_LessonScrubSlider> {
  double? _draggingMs;

  @override
  void didUpdateWidget(covariant _LessonScrubSlider oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session != widget.session) {
      _draggingMs = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<_GestureScrubPreview?>(
      valueListenable: widget.gestureScrubNotifier,
      builder: (context, gesturePreview, _) {
        return ValueListenableBuilder<LessonPlaybackProgress>(
          valueListenable: widget.session.progressNotifier,
          builder: (context, progress, _) {
            final hasDuration = progress.durationMs > 0;
            final maxMs =
                hasDuration ? progress.durationMs.toDouble() : 1000.0;

            final rawPosMs = _draggingMs ??
                (gesturePreview != null
                    ? (gesturePreview.targetSecs * 1000).toDouble()
                    : progress.positionMs.toDouble());
            final clampedPosMs =
                hasDuration ? rawPosMs.clamp(0.0, maxMs) : 0.0;
            final bufferedMs = hasDuration
                ? progress.bufferedMs.toDouble().clamp(0.0, maxMs)
                : 0.0;

            return SizedBox(
              height: 22,
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 3.2,
                  activeTrackColor: _kJadeAccent,
                  secondaryActiveTrackColor:
                      Colors.white.withValues(alpha: 0.36),
                  inactiveTrackColor: Colors.white.withValues(alpha: 0.16),
                  disabledActiveTrackColor:
                      _kJadeDeep.withValues(alpha: 0.45),
                  disabledInactiveTrackColor:
                      Colors.white.withValues(alpha: 0.12),
                  thumbColor: Colors.white,
                  overlayColor: _kJadeAccent.withValues(alpha: 0.22),
                  thumbShape: RoundSliderThumbShape(
                    enabledThumbRadius: _draggingMs != null ? 7.0 : 5.5,
                    disabledThumbRadius: 4.0,
                  ),
                  overlayShape: const RoundSliderOverlayShape(
                    overlayRadius: 12.0,
                  ),
                ),
                child: Slider(
                  value: clampedPosMs,
                  min: 0.0,
                  max: maxMs,
                  secondaryTrackValue: bufferedMs,
                  onChangeStart: hasDuration
                      ? (val) {
                          setState(() => _draggingMs = val);
                          widget.sliderPreviewSecsNotifier.value =
                              (val / 1000).round();
                          widget.onScrubActiveChanged(true);
                        }
                      : null,
                  onChanged: hasDuration
                      ? (val) {
                          setState(() => _draggingMs = val);
                          widget.sliderPreviewSecsNotifier.value =
                              (val / 1000).round();
                        }
                      : null,
                  onChangeEnd: hasDuration
                      ? (val) {
                          final targetSecs = (val / 1000).round();
                          setState(() => _draggingMs = null);
                          widget.sliderPreviewSecsNotifier.value = null;
                          widget.onScrubActiveChanged(false);
                          unawaited(widget.session.seekTo(targetSecs));
                        }
                      : null,
                ),
              ),
            );
          },
        );
      },
    );
  }
}
