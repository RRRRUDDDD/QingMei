import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:window_manager/window_manager.dart';

import '../../core/controllers/controllers.dart';
import '../../core/models/course_models.dart';
import '../../core/player/player.dart';
import '../../core/state/app_providers.dart';
import '../../core/theme/cupertino_theme.dart';
import '../../core/utils/formatters.dart';

/// Pure Apple HIG compliant lesson & teacher-video player powered by the shared
/// native `media_kit` (`libmpv`) engine (`LessonMediaKitSession`).
///
/// Strict Cupertino purity guarantees:
/// - Zero `package:flutter/material.dart` or `material_ui` dependencies.
/// - Passes `controls: NoVideoControls` to `Video` so `media_kit_video` never
///   mounts Material `AdaptiveVideoControls` inside `CupertinoApp`.
/// - Zero `BackdropFilter` blur layers; uses high-contrast Apple AVKit-inspired
///   translucent dark surfaces and hairline borders.
class CupertinoLessonPlayerWidget extends ConsumerStatefulWidget {
  const CupertinoLessonPlayerWidget({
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
  final LessonPlaybackHeartbeatCallback? onHeartbeat;
  final bool compact;

  @override
  ConsumerState<CupertinoLessonPlayerWidget> createState() =>
      _CupertinoLessonPlayerWidgetState();
}

@immutable
class _CupertinoOsdPayload {
  const _CupertinoOsdPayload({
    required this.icon,
    required this.label,
  });

  final IconData icon;
  final String label;
}

class _CupertinoLessonPlayerWidgetState
    extends ConsumerState<CupertinoLessonPlayerWidget>
    with SingleTickerProviderStateMixin {
  static const Color _stageFill = Color(0xFF0B1110);
  static const Duration _hudAutoHideDelay = Duration(seconds: 3);

  static bool get _isTestEnv => LessonMediaKitSession.isFlutterTestEnv;
  static bool get _isWindows => !kIsWeb && Platform.isWindows;
  static bool get _isAndroid => !kIsWeb && Platform.isAndroid;

  late final LessonMediaKitSession _session;
  PlayerFullscreenNotifier? _fullscreenNotifier;

  final FocusNode _focusNode = FocusNode(debugLabel: 'CupertinoLessonPlayer');

  // Fine-grained UI state notifiers to prevent 60Hz full-tree rebuilds.
  final ValueNotifier<bool> _hudVisibleNotifier = ValueNotifier<bool>(true);
  final ValueNotifier<int?> _scrubPreviewMsNotifier = ValueNotifier<int?>(null);
  final ValueNotifier<_CupertinoOsdPayload?> _osdNotifier =
      ValueNotifier<_CupertinoOsdPayload?>(null);
  late final ValueNotifier<({int position, int duration})> _toolbarSecsNotifier;

  late final AnimationController _osdAnimController;
  late final Animation<double> _osdOpacity;

  Timer? _hudHideTimer;
  DateTime? _lastHoverWakeAt;
  bool _isFullscreen = false;
  bool _isHoveringHudBar = false;
  bool _isScrubbingBar = false;

  // Stage gesture state
  double _lastDoubleTapLocalX = 0.0;
  bool _isStageScrubbing = false;
  int _stageScrubStartSecs = 0;
  double _stageScrubAccumDx = 0.0;
  bool _isVolumeDragging = false;
  double _volumeDragStart = 100.0;
  double _volumeDragAccumDy = 0.0;

  @override
  void initState() {
    super.initState();
    _fullscreenNotifier = ref.read(playerFullscreenProvider.notifier);

    _osdAnimController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );
    _osdOpacity = TweenSequence<double>(<TweenSequenceItem<double>>[
      TweenSequenceItem<double>(
        tween: ConstantTween<double>(1.0),
        weight: 72,
      ),
      TweenSequenceItem<double>(
        tween: Tween<double>(begin: 1.0, end: 0.0)
            .chain(CurveTween(curve: Curves.easeOutCubic)),
        weight: 28,
      ),
    ]).animate(_osdAnimController);
    _osdAnimController.addStatusListener((status) {
      if (status == AnimationStatus.completed &&
          !_isStageScrubbing &&
          !_isVolumeDragging) {
        _osdNotifier.value = null;
      }
    });

    _session = LessonMediaKitSession(
      playInfo: widget.playInfo,
      controller: widget.controller,
      onPositionChanged: widget.onPositionChanged,
      onHeartbeat: widget.onHeartbeat,
    );

    _toolbarSecsNotifier = ValueNotifier<({int position, int duration})>((
      position: _session.positionSecs,
      duration: _session.durationSecs,
    ));

    _session.progressNotifier.addListener(_syncToolbarSeconds);
    _session.playingNotifier.addListener(_handlePlayingStateChanged);
    _session.errorNotifier.addListener(_handleErrorStateChanged);
  }

  void _syncToolbarSeconds() {
    final p = _session.progressNotifier.value;
    final cur = _toolbarSecsNotifier.value;
    final nextPos = p.positionSecs;
    final nextDur = p.durationSecs;
    if (nextPos != cur.position || nextDur != cur.duration) {
      _toolbarSecsNotifier.value = (position: nextPos, duration: nextDur);
    }
  }

  void _handlePlayingStateChanged() {
    if (!mounted) return;
    if (_session.playingNotifier.value) {
      _scheduleHudAutoHide();
    } else {
      _hudHideTimer?.cancel();
      _hudVisibleNotifier.value = true;
    }
  }

  void _handleErrorStateChanged() {
    if (!mounted) return;
    if (_session.errorNotifier.value != null) {
      _hudHideTimer?.cancel();
      _hudVisibleNotifier.value = true;
    }
  }

  @override
  void didUpdateWidget(covariant CupertinoLessonPlayerWidget oldWidget) {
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
      _scrubPreviewMsNotifier.value = null;
      _isStageScrubbing = false;
      _isVolumeDragging = false;
      _isScrubbingBar = false;
      _osdAnimController.stop();
      _osdNotifier.value = null;
      _hudHideTimer?.cancel();
      _hudVisibleNotifier.value = true;
      unawaited(
        _session.switchPlayInfo(
          widget.playInfo,
          previousHeartbeatCallback: oldWidget.onHeartbeat,
        ),
      );
      _syncToolbarSeconds();
    }
  }

  @override
  void dispose() {
    _hudHideTimer?.cancel();
    _hudHideTimer = null;

    _session.progressNotifier.removeListener(_syncToolbarSeconds);
    _session.playingNotifier.removeListener(_handlePlayingStateChanged);
    _session.errorNotifier.removeListener(_handleErrorStateChanged);

    if (_isFullscreen) {
      _restoreSystemAfterFullscreen(fromDispose: true);
    }

    _osdAnimController.dispose();
    _focusNode.dispose();
    _hudVisibleNotifier.dispose();
    _scrubPreviewMsNotifier.dispose();
    _osdNotifier.dispose();
    _toolbarSecsNotifier.dispose();
    _session.dispose();
    super.dispose();
  }

  /// Public seek API preserved for external state callers & controllers.
  Future<void> seekTo(int seconds) => _session.seekTo(seconds);

  /// Public pause API preserved for external state callers & controllers.
  Future<void> pause() => _session.pause();

  void _revealHud({bool autoHide = true}) {
    if (!_hudVisibleNotifier.value) {
      _hudVisibleNotifier.value = true;
    }
    if (autoHide) {
      _scheduleHudAutoHide();
    } else {
      _hudHideTimer?.cancel();
    }
  }

  void _toggleHudVisibility() {
    if (_hudVisibleNotifier.value) {
      if (_session.playingNotifier.value &&
          _session.errorNotifier.value == null) {
        _hudHideTimer?.cancel();
        _hudVisibleNotifier.value = false;
      } else {
        _scheduleHudAutoHide();
      }
    } else {
      _revealHud();
    }
  }

  void _scheduleHudAutoHide() {
    _hudHideTimer?.cancel();
    // Avoid pending background timers in flutter_test so tests that finish
    // immediately after interacting never trigger verifyNoPendingTimers.
    if (_isTestEnv) return;
    if (!_session.playingNotifier.value ||
        _session.errorNotifier.value != null ||
        _isHoveringHudBar ||
        _isScrubbingBar ||
        _isStageScrubbing) {
      return;
    }
    _hudHideTimer = Timer(_hudAutoHideDelay, () {
      if (!mounted) return;
      if (_session.playingNotifier.value &&
          _session.errorNotifier.value == null &&
          !_isHoveringHudBar &&
          !_isScrubbingBar &&
          !_isStageScrubbing) {
        _hudVisibleNotifier.value = false;
      }
    });
  }

  void _setHoveringHudBar(bool hovering) {
    _isHoveringHudBar = hovering;
    if (hovering) {
      _revealHud(autoHide: false);
    } else {
      _scheduleHudAutoHide();
    }
  }

  void _onDesktopMouseMove() {
    final now = DateTime.now();
    if (!_hudVisibleNotifier.value ||
        _lastHoverWakeAt == null ||
        now.difference(_lastHoverWakeAt!) >
            const Duration(milliseconds: 250)) {
      _lastHoverWakeAt = now;
      _revealHud();
    }
  }

  void _showOsd(IconData icon, String label, {bool hold = false}) {
    _osdNotifier.value = _CupertinoOsdPayload(icon: icon, label: label);
    if (hold) {
      _osdAnimController.stop();
      _osdAnimController.value = 0.0;
    } else {
      _osdAnimController.forward(from: 0.0);
    }
  }

  void _releaseHeldOsd() {
    if (_osdNotifier.value != null) {
      _osdAnimController.forward(from: 0.65);
    }
  }

  static IconData _volumeIconFor(double volume, bool muted) {
    if (muted || volume <= 0.5) return CupertinoIcons.speaker_slash_fill;
    if (volume < 35.0) return CupertinoIcons.speaker_1_fill;
    if (volume < 70.0) return CupertinoIcons.speaker_2_fill;
    return CupertinoIcons.speaker_3_fill;
  }

  void _enterFullscreen() {
    if (_isFullscreen || widget.compact) return;
    _isFullscreen = true;
    if (_isAndroid && !_isTestEnv) {
      unawaited(
        SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky),
      );
      unawaited(
        SystemChrome.setPreferredOrientations(const <DeviceOrientation>[
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ]),
      );
    } else if (_isWindows && !_isTestEnv) {
      try {
        WindowManager.instance.getCurrent()?.isFullScreen = true;
      } catch (_) {}
    }
    _fullscreenNotifier?.setFullscreen(true);
    _revealHud();
    if (mounted) setState(() {});
  }

  void _exitFullscreen() {
    if (!_isFullscreen) return;
    _restoreSystemAfterFullscreen(fromDispose: false);
    _revealHud();
    if (mounted) setState(() {});
  }

  void _toggleFullscreen() {
    if (widget.compact) return;
    if (_isFullscreen) {
      _exitFullscreen();
    } else {
      _enterFullscreen();
    }
  }

  void _restoreSystemAfterFullscreen({required bool fromDispose}) {
    _isFullscreen = false;
    if (_isAndroid && !_isTestEnv) {
      unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
      unawaited(
        SystemChrome.setPreferredOrientations(const <DeviceOrientation>[
          DeviceOrientation.portraitUp,
          DeviceOrientation.portraitDown,
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ]),
      );
    } else if (_isWindows && !_isTestEnv) {
      try {
        WindowManager.instance.getCurrent()?.isFullScreen = false;
      } catch (_) {}
    }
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

  Future<void> _pickSpeed() async {
    final currentSpeed = _session.speedNotifier.value;
    final picked = await showCupertinoModalPopup<double>(
      context: context,
      builder: (ctx) => CupertinoActionSheet(
        title: const Text('播放倍速'),
        actions: <Widget>[
          for (final s in kLessonPlaybackSpeeds)
            CupertinoActionSheetAction(
              isDefaultAction: (s - currentSpeed).abs() < 0.01,
              onPressed: () => Navigator.of(ctx).pop(s),
              child: Text(formatPlaybackSpeed(s)),
            ),
        ],
        cancelButton: CupertinoActionSheetAction(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('取消'),
        ),
      ),
    );
    if (picked == null || !mounted) return;
    await _session.setSpeed(picked);
    _showOsd(CupertinoIcons.speedometer, '倍速 ${formatPlaybackSpeed(picked)}');
    _revealHud();
  }

  Future<void> _pickQuality() async {
    final qualities = _session.qualitiesNotifier.value;
    if (qualities.length <= 1) return;
    final active = _session.activeQualityNotifier.value;

    final picked = await showCupertinoModalPopup<LessonStreamQuality>(
      context: context,
      builder: (ctx) => CupertinoActionSheet(
        title: const Text('视频清晰度'),
        actions: <Widget>[
          for (final q in qualities)
            CupertinoActionSheetAction(
              isDefaultAction: q == active,
              onPressed: () => Navigator.of(ctx).pop(q),
              child: Text(q.label),
            ),
        ],
        cancelButton: CupertinoActionSheetAction(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('取消'),
        ),
      ),
    );
    if (picked == null || !mounted) return;
    await _session.selectQuality(picked);
    _showOsd(CupertinoIcons.sparkles, '画质 ${picked.shortLabel}');
    _revealHud();
  }

  static bool _isEditableTextFocused() {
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

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (_isEditableTextFocused()) {
      return KeyEventResult.ignored;
    }
    final isDown = event is KeyDownEvent;
    final isRepeat = event is KeyRepeatEvent;
    if (!isDown && !isRepeat) {
      return KeyEventResult.ignored;
    }

    final hw = HardwareKeyboard.instance;
    final hasModifier =
        hw.isControlPressed || hw.isMetaPressed || hw.isAltPressed;
    if (hasModifier) {
      return KeyEventResult.ignored;
    }

    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.space && isDown) {
      final willPlay = !_session.playingNotifier.value;
      unawaited(_session.togglePlay());
      _showOsd(
        willPlay ? CupertinoIcons.play_fill : CupertinoIcons.pause_fill,
        willPlay ? '继续播放' : '已暂停',
      );
      _revealHud();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      unawaited(_session.seekBy(-15));
      _showOsd(CupertinoIcons.gobackward_15, '快退 15 秒');
      _revealHud();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      unawaited(_session.seekBy(15));
      _showOsd(CupertinoIcons.goforward_15, '快进 15 秒');
      _revealHud();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      final next = (_session.mutedNotifier.value
              ? 10.0
              : (_session.volumeNotifier.value + 10.0))
          .clamp(0.0, 100.0);
      unawaited(_session.setVolume(next));
      _showOsd(_volumeIconFor(next, false), '音量 ${next.round()}%');
      _revealHud();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      final next = (_session.mutedNotifier.value
              ? 0.0
              : (_session.volumeNotifier.value - 10.0))
          .clamp(0.0, 100.0);
      unawaited(_session.setVolume(next));
      _showOsd(_volumeIconFor(next, next <= 0.5), '音量 ${next.round()}%');
      _revealHud();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyM && isDown) {
      final nextMuted = !_session.mutedNotifier.value;
      unawaited(_session.toggleMute());
      final vol = _session.volumeNotifier.value;
      _showOsd(
        _volumeIconFor(vol, nextMuted),
        nextMuted ? '已静音' : '音量 ${vol.round()}%',
      );
      _revealHud();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyF && isDown && !widget.compact) {
      _toggleFullscreen();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape && isDown && _isFullscreen) {
      _exitFullscreen();
      return KeyEventResult.handled;
    }

    return KeyEventResult.ignored;
  }

  void _handlePointerScroll(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    if (event.scrollDelta.dy == 0) return;
    final step = event.scrollDelta.dy < 0 ? 5.0 : -5.0;
    final current =
        _session.mutedNotifier.value ? 0.0 : _session.volumeNotifier.value;
    final next = (current + step).clamp(0.0, 100.0);
    unawaited(_session.setVolume(next));
    _showOsd(_volumeIconFor(next, next <= 0.5), '音量 ${next.round()}%');
    _revealHud();
  }

  void _onStageSingleTap() {
    if (!_isEditableTextFocused() && !_focusNode.hasFocus) {
      _focusNode.requestFocus();
    }
    _toggleHudVisibility();
  }

  void _onStageDoubleTap(double stageWidth) {
    if (!widget.playInfo.isPlayable) return;
    if (stageWidth > 0 && _lastDoubleTapLocalX < stageWidth / 3.0) {
      unawaited(_session.seekBy(-15));
      _showOsd(CupertinoIcons.gobackward_15, '快退 15 秒');
      _revealHud();
    } else if (stageWidth > 0 &&
        _lastDoubleTapLocalX > (stageWidth * 2.0 / 3.0)) {
      unawaited(_session.seekBy(15));
      _showOsd(CupertinoIcons.goforward_15, '快进 15 秒');
      _revealHud();
    } else {
      final willPlay = !_session.playingNotifier.value;
      unawaited(_session.togglePlay());
      _showOsd(
        willPlay ? CupertinoIcons.play_fill : CupertinoIcons.pause_fill,
        willPlay ? '继续播放' : '已暂停',
      );
      _revealHud();
    }
  }

  void _onStageHorizontalDragStart(DragStartDetails details) {
    if (!widget.playInfo.isPlayable || _session.errorNotifier.value != null) {
      return;
    }
    _isStageScrubbing = true;
    _stageScrubStartSecs = _session.positionSecs;
    _stageScrubAccumDx = 0.0;
    _scrubPreviewMsNotifier.value = _stageScrubStartSecs * 1000;
    _hudHideTimer?.cancel();
  }

  void _onStageHorizontalDragUpdate(
    DragUpdateDetails details,
    double stageWidth,
  ) {
    if (!_isStageScrubbing || stageWidth <= 0) return;
    _stageScrubAccumDx += details.delta.dx;
    final durSecs = _session.durationSecs;
    final spanSecs = durSecs > 0 ? math.min(durSecs, 180) : 120;
    final deltaSecs = ((_stageScrubAccumDx / stageWidth) * spanSecs).round();
    final maxSecs = durSecs > 0 ? durSecs : 86400;
    final targetSecs = (_stageScrubStartSecs + deltaSecs).clamp(0, maxSecs);
    final appliedDelta = targetSecs - _stageScrubStartSecs;
    _scrubPreviewMsNotifier.value = targetSecs * 1000;
    final sign = appliedDelta >= 0 ? '+$appliedDelta' : '$appliedDelta';
    _showOsd(
      appliedDelta >= 0
          ? CupertinoIcons.forward_fill
          : CupertinoIcons.backward_fill,
      '${formatDurationSecs(targetSecs)} (${sign}s)',
      hold: true,
    );
  }

  void _onStageHorizontalDragEnd(DragEndDetails details) {
    if (!_isStageScrubbing) return;
    final previewMs = _scrubPreviewMsNotifier.value;
    _isStageScrubbing = false;
    _scrubPreviewMsNotifier.value = null;
    _releaseHeldOsd();
    if (previewMs != null) {
      unawaited(_session.seekTo(previewMs ~/ 1000));
    }
    _scheduleHudAutoHide();
  }

  void _onStageHorizontalDragCancel() {
    if (!_isStageScrubbing) return;
    _isStageScrubbing = false;
    _scrubPreviewMsNotifier.value = null;
    _releaseHeldOsd();
    _scheduleHudAutoHide();
  }

  void _onStageVerticalDragStart(
    DragStartDetails details,
    double stageWidth,
  ) {
    // Only right side of stage controls volume per Apple HIG / player gesture spec.
    if (stageWidth <= 0 || details.localPosition.dx < stageWidth * 0.5) {
      _isVolumeDragging = false;
      return;
    }
    _isVolumeDragging = true;
    _volumeDragStart =
        _session.mutedNotifier.value ? 0.0 : _session.volumeNotifier.value;
    _volumeDragAccumDy = 0.0;
  }

  void _onStageVerticalDragUpdate(
    DragUpdateDetails details,
    double stageHeight,
  ) {
    if (!_isVolumeDragging || stageHeight <= 0) return;
    _volumeDragAccumDy += -details.delta.dy;
    final effectiveHeight = math.max(stageHeight * 0.72, 90.0);
    final deltaVol = (_volumeDragAccumDy / effectiveHeight) * 100.0;
    final nextVol = (_volumeDragStart + deltaVol).clamp(0.0, 100.0);
    unawaited(_session.setVolume(nextVol));
    _showOsd(
      _volumeIconFor(nextVol, nextVol <= 0.5),
      '音量 ${nextVol.round()}%',
      hold: true,
    );
  }

  void _onStageVerticalDragEnd(DragEndDetails details) {
    if (!_isVolumeDragging) return;
    _isVolumeDragging = false;
    _releaseHeldOsd();
  }

  void _onStageVerticalDragCancel() {
    if (!_isVolumeDragging) return;
    _isVolumeDragging = false;
    _releaseHeldOsd();
  }

  void _onStageLongPressStart(LongPressStartDetails details) {
    if (!widget.playInfo.isPlayable || !_session.playingNotifier.value) {
      return;
    }
    HapticFeedback.lightImpact();
    unawaited(_session.startSpeedBoost(2.0));
  }

  void _onStageLongPressEnd() {
    if (_session.speedBoostingNotifier.value) {
      unawaited(_session.endSpeedBoost());
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.qmCupertino;
    final stage = Focus(
      focusNode: _focusNode,
      onKeyEvent: _handleKeyEvent,
      child: ColoredBox(
        color: _stageFill,
        child: _buildInteractiveStage(p),
      ),
    );

    if (!widget.compact && _isFullscreen) {
      return LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.hasBoundedWidth && constraints.hasBoundedHeight) {
            return SizedBox.expand(child: stage);
          }
          return AspectRatio(aspectRatio: 16 / 9, child: stage);
        },
      );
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
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          AspectRatio(
            aspectRatio: 16 / 9,
            child: stage,
          ),
          _buildBottomStudyToolbar(p),
        ],
      ),
    );
  }

  Widget _buildInteractiveStage(QingMeiCupertinoPalette p) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final stageWidth = constraints.maxWidth;
        final stageHeight = constraints.maxHeight;

        return ValueListenableBuilder<bool>(
          valueListenable: _hudVisibleNotifier,
          builder: (context, hudVisible, child) {
            final hideCursor =
                _isFullscreen && !hudVisible && !_isHoveringHudBar;
            return MouseRegion(
              cursor:
                  hideCursor ? SystemMouseCursors.none : MouseCursor.defer,
              onEnter: (_) => _onDesktopMouseMove(),
              onHover: (_) => _onDesktopMouseMove(),
              child: child,
            );
          },
          child: Listener(
            onPointerSignal: _handlePointerScroll,
            child: Stack(
              fit: StackFit.expand,
              children: <Widget>[
                // 1. Video surface or headless Cupertino fallback
                _buildVideoOrFallbackLayer(),

                // 2. Pure-audio cover card when audioOnly is active
                _buildPureAudioCoverLayer(),

                // 3. Compliant self & drifting watermarks
                LessonWatermarkOverlay(playInfo: widget.playInfo),

                // 4. Touch & mouse gesture catcher over the stage
                GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onTap: _onStageSingleTap,
                  onDoubleTapDown: (d) =>
                      _lastDoubleTapLocalX = d.localPosition.dx,
                  onDoubleTap: () => _onStageDoubleTap(stageWidth),
                  onHorizontalDragStart: _onStageHorizontalDragStart,
                  onHorizontalDragUpdate: (d) =>
                      _onStageHorizontalDragUpdate(d, stageWidth),
                  onHorizontalDragEnd: _onStageHorizontalDragEnd,
                  onHorizontalDragCancel: _onStageHorizontalDragCancel,
                  onVerticalDragStart: (d) =>
                      _onStageVerticalDragStart(d, stageWidth),
                  onVerticalDragUpdate: (d) =>
                      _onStageVerticalDragUpdate(d, stageHeight),
                  onVerticalDragEnd: _onStageVerticalDragEnd,
                  onVerticalDragCancel: _onStageVerticalDragCancel,
                  onLongPressStart: _onStageLongPressStart,
                  onLongPressEnd: (_) => _onStageLongPressEnd(),
                  onLongPressCancel: _onStageLongPressEnd,
                  child: const SizedBox.expand(),
                ),

                // 5. Buffering / preparing CupertinoActivityIndicator
                _buildBufferingLayer(),

                // 6. Top 2.0x long-press speed boost pill
                _buildSpeedBoostPill(),

                // 7. Transient Cupertino OSD pill (seek / volume / play / rate)
                _buildOsdPillLayer(),

                // 8. Fullscreen top title & collapse bar
                if (_isFullscreen && !widget.compact)
                  _buildFullscreenTopBar(),

                // 9. Error card with CupertinoButton retry (sits above gestures)
                _buildErrorLayer(p),

                // 10. Auto-hiding bottom Cupertino HUD bar
                _buildBottomHudLayer(stageWidth),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildVideoOrFallbackLayer() {
    final videoCtrl = _session.videoController;
    if (videoCtrl != null) {
      return Video(
        controller: videoCtrl,
        controls: NoVideoControls,
        fill: _stageFill,
      );
    }

    // Headless FLUTTER_TEST / fallback stage
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[
        _session.audioOnlyNotifier,
        _session.errorNotifier,
        _session.preparingNotifier,
      ]),
      builder: (context, _) {
        if (_session.audioOnlyNotifier.value ||
            _session.errorNotifier.value != null ||
            _session.preparingNotifier.value) {
          return const SizedBox.shrink();
        }
        final title = widget.playInfo.title.isNotEmpty
            ? widget.playInfo.title
            : '课程播放';
        return Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                const Icon(
                  CupertinoIcons.play_circle_fill,
                  size: 44,
                  color: CupertinoColors.white,
                ),
                const SizedBox(height: 8),
                Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w500,
                    color: CupertinoColors.white,
                    decoration: TextDecoration.none,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildPureAudioCoverLayer() {
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[
        _session.audioOnlyNotifier,
        _session.playingNotifier,
        _session.errorNotifier,
      ]),
      builder: (context, _) {
        if (!_session.audioOnlyNotifier.value ||
            _session.errorNotifier.value != null) {
          return const SizedBox.shrink();
        }
        final playing = _session.playingNotifier.value;
        final title = widget.playInfo.title.isNotEmpty
            ? widget.playInfo.title
            : '课程纯音频';
        return IgnorePointer(
          child: DecoratedBox(
            decoration: const BoxDecoration(
              gradient: RadialGradient(
                radius: 0.95,
                colors: <Color>[
                  Color(0xFF15293B),
                  _stageFill,
                ],
              ),
            ),
            child: Center(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 44),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 360),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Container(
                          width: 54,
                          height: 54,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: const Color(0x290A84FF),
                            border: Border.all(
                              color: const Color(0x660A84FF),
                              width: 1,
                            ),
                          ),
                          child: const Icon(
                            CupertinoIcons.headphones,
                            size: 26,
                            color: Color(0xFF64D2FF),
                          ),
                        ),
                        const SizedBox(height: 10),
                        Text(
                          title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: CupertinoColors.white,
                            decoration: TextDecoration.none,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          playing ? '纯音频零解码播放中 · 省流省电' : '纯音频模式已就绪',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 12,
                            color: Color(0xB3FFFFFF),
                            decoration: TextDecoration.none,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildBufferingLayer() {
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[
        _session.preparingNotifier,
        _session.bufferingNotifier,
        _session.errorNotifier,
      ]),
      builder: (context, _) {
        if (_session.errorNotifier.value != null) {
          return const SizedBox.shrink();
        }
        final isPreparing = _session.preparingNotifier.value;
        final isBuffering = _session.bufferingNotifier.value;
        if (!isPreparing && !isBuffering) {
          return const SizedBox.shrink();
        }
        return IgnorePointer(
          child: Center(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                color: const Color(0xCC1C1C1E),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: const Color(0x28FFFFFF),
                  width: QingMeiCupertinoMetrics.hairline,
                ),
              ),
              child: const CupertinoActivityIndicator(
                radius: 12,
                color: CupertinoColors.white,
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildSpeedBoostPill() {
    return ValueListenableBuilder<bool>(
      valueListenable: _session.speedBoostingNotifier,
      builder: (context, boosting, _) {
        if (!boosting) return const SizedBox.shrink();
        return Positioned(
          top: 12,
          left: 16,
          right: 16,
          child: IgnorePointer(
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xD91C1C1E),
                  borderRadius:
                      BorderRadius.circular(QingMeiCupertinoMetrics.pillRadius),
                  border: Border.all(
                    color: const Color(0x38FFFFFF),
                    width: QingMeiCupertinoMetrics.hairline,
                  ),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Icon(
                      CupertinoIcons.forward_fill,
                      size: 13,
                      color: Color(0xFF64D2FF),
                    ),
                    SizedBox(width: 6),
                    Text(
                      '2.0x 倍速播放中',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: CupertinoColors.white,
                        decoration: TextDecoration.none,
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

  Widget _buildOsdPillLayer() {
    return ValueListenableBuilder<_CupertinoOsdPayload?>(
      valueListenable: _osdNotifier,
      builder: (context, payload, _) {
        if (payload == null) return const SizedBox.shrink();
        return IgnorePointer(
          child: Center(
            child: FadeTransition(
              opacity: _osdOpacity,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xDD1C1C1E),
                  borderRadius:
                      BorderRadius.circular(QingMeiCupertinoMetrics.pillRadius),
                  border: Border.all(
                    color: const Color(0x33FFFFFF),
                    width: QingMeiCupertinoMetrics.hairline,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Icon(
                      payload.icon,
                      size: 15,
                      color: CupertinoColors.white,
                    ),
                    const SizedBox(width: 7),
                    Text(
                      payload.label,
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: CupertinoColors.white,
                        fontFeatures: <FontFeature>[
                          FontFeature.tabularFigures(),
                        ],
                        decoration: TextDecoration.none,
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

  Widget _buildFullscreenTopBar() {
    return ValueListenableBuilder<bool>(
      valueListenable: _hudVisibleNotifier,
      builder: (context, hudVisible, _) {
        final title = widget.playInfo.title.isNotEmpty
            ? widget.playInfo.title
            : '课程播放';
        return Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: IgnorePointer(
            ignoring: !hudVisible,
            child: AnimatedOpacity(
              opacity: hudVisible ? 1.0 : 0.0,
              duration: const Duration(milliseconds: 200),
              child: DecoratedBox(
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: <Color>[
                      Color(0xB8000000),
                      Color(0x00000000),
                    ],
                  ),
                ),
                child: SafeArea(
                  bottom: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 10, 16, 14),
                    child: Row(
                      children: <Widget>[
                        CupertinoButton(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          minimumSize: Size.zero,
                          color: const Color(0x991C1C1E),
                          borderRadius: BorderRadius.circular(10),
                          onPressed: _exitFullscreen,
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              Icon(
                                CupertinoIcons.chevron_down,
                                size: 15,
                                color: CupertinoColors.white,
                              ),
                              SizedBox(width: 4),
                              Text(
                                '退出全屏',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: CupertinoColors.white,
                                  decoration: TextDecoration.none,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w600,
                              color: CupertinoColors.white,
                              decoration: TextDecoration.none,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildErrorLayer(QingMeiCupertinoPalette p) {
    return ValueListenableBuilder<String?>(
      valueListenable: _session.errorNotifier,
      builder: (context, error, _) {
        if (error == null || error.isEmpty) {
          return const SizedBox.shrink();
        }
        return Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 340),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 14,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xE61C1C1E),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: const Color(0x33FFFFFF),
                      width: QingMeiCupertinoMetrics.hairline,
                    ),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Icon(
                        CupertinoIcons.exclamationmark_triangle_fill,
                        size: 26,
                        color: p.warning,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        error,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 13,
                          height: 1.4,
                          color: CupertinoColors.white,
                          decoration: TextDecoration.none,
                        ),
                      ),
                      const SizedBox(height: 12),
                      CupertinoButton(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 7,
                        ),
                        minimumSize: Size.zero,
                        color: CupertinoColors.systemBlue,
                        borderRadius: BorderRadius.circular(
                          QingMeiCupertinoMetrics.pillRadius,
                        ),
                        onPressed: () => unawaited(_session.retry()),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Icon(
                              CupertinoIcons.refresh,
                              size: 14,
                              color: CupertinoColors.white,
                            ),
                            SizedBox(width: 5),
                            Text(
                              '重试',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: CupertinoColors.white,
                                decoration: TextDecoration.none,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildBottomHudLayer(double stageWidth) {
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[
        _hudVisibleNotifier,
        _session.errorNotifier,
      ]),
      builder: (context, _) {
        if (_session.errorNotifier.value != null) {
          return const SizedBox.shrink();
        }
        final hudVisible = _hudVisibleNotifier.value;
        final showVolumeBar = stageWidth >= 480;
        final showMuteButton = stageWidth >= 370;
        final showQualityInHud = stageWidth >= 360 || _isFullscreen;

        return Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: IgnorePointer(
            ignoring: !hudVisible,
            child: AnimatedOpacity(
              opacity: hudVisible ? 1.0 : 0.0,
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              child: MouseRegion(
                onEnter: (_) => _setHoveringHudBar(true),
                onExit: (_) => _setHoveringHudBar(false),
                child: DecoratedBox(
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: <Color>[
                        Color(0x00000000),
                        Color(0xB8060908),
                      ],
                    ),
                  ),
                  child: SafeArea(
                    top: false,
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(
                        _isFullscreen ? 16 : 8,
                        10,
                        _isFullscreen ? 16 : 8,
                        _isFullscreen ? 14 : 8,
                      ),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xD91C1C1E),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: const Color(0x28FFFFFF),
                            width: QingMeiCupertinoMetrics.hairline,
                          ),
                        ),
                        child: Row(
                          children: <Widget>[
                            // Play / Pause button
                            ValueListenableBuilder<bool>(
                              valueListenable: _session.playingNotifier,
                              builder: (context, playing, _) =>
                                  _CupertinoHudIconButton(
                                icon: playing
                                    ? CupertinoIcons.pause_fill
                                    : CupertinoIcons.play_fill,
                                onPressed: () {
                                  unawaited(_session.togglePlay());
                                  _revealHud();
                                },
                              ),
                            ),
                            const SizedBox(width: 6),

                            // Tabular position + custom scrub bar + tabular duration
                            Expanded(
                              child: _CupertinoTimelineScrubber(
                                progressListenable: _session.progressNotifier,
                                previewMsNotifier: _scrubPreviewMsNotifier,
                                onScrubStart: () {
                                  _isScrubbingBar = true;
                                  _hudHideTimer?.cancel();
                                },
                                onScrubCommit: (targetSecs) {
                                  _isScrubbingBar = false;
                                  unawaited(_session.seekTo(targetSecs));
                                  _scheduleHudAutoHide();
                                },
                                onScrubCancel: () {
                                  _isScrubbingBar = false;
                                  _scheduleHudAutoHide();
                                },
                              ),
                            ),

                            // Desktop / tablet mute + compact custom volume bar
                            if (showMuteButton) ...<Widget>[
                              const SizedBox(width: 6),
                              ListenableBuilder(
                                listenable: Listenable.merge(<Listenable>[
                                  _session.volumeNotifier,
                                  _session.mutedNotifier,
                                ]),
                                builder: (context, _) {
                                  final vol = _session.volumeNotifier.value;
                                  final muted = _session.mutedNotifier.value;
                                  return Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: <Widget>[
                                      _CupertinoHudIconButton(
                                        icon: _volumeIconFor(vol, muted),
                                        iconSize: 15,
                                        onPressed: () {
                                          unawaited(_session.toggleMute());
                                          _revealHud();
                                        },
                                      ),
                                      if (showVolumeBar) ...<Widget>[
                                        const SizedBox(width: 4),
                                        _CupertinoVolumeBar(
                                          volume: muted ? 0.0 : vol,
                                          onChanged: (nextVol) {
                                            unawaited(
                                              _session.setVolume(nextVol),
                                            );
                                            _revealHud();
                                          },
                                        ),
                                      ],
                                    ],
                                  );
                                },
                              ),
                            ],

                            // Quality selector pill (when >1 quality)
                            if (showQualityInHud)
                              ListenableBuilder(
                                listenable: Listenable.merge(<Listenable>[
                                  _session.qualitiesNotifier,
                                  _session.activeQualityNotifier,
                                ]),
                                builder: (context, _) {
                                  final qualities =
                                      _session.qualitiesNotifier.value;
                                  if (qualities.length <= 1) {
                                    return const SizedBox.shrink();
                                  }
                                  final active =
                                      _session.activeQualityNotifier.value;
                                  final label = (_isFullscreen || widget.compact)
                                      ? (active?.shortLabel ?? '画质')
                                      : '画质';
                                  return Padding(
                                    padding: const EdgeInsets.only(left: 6),
                                    child: _CupertinoHudPillButton(
                                      label: label,
                                      onPressed: _pickQuality,
                                    ),
                                  );
                                },
                              ),

                            // Speed selector pill
                            const SizedBox(width: 6),
                            ValueListenableBuilder<double>(
                              valueListenable: _session.speedNotifier,
                              builder: (context, speed, _) {
                                final isNormal = (speed - 1.0).abs() < 0.01;
                                final label = (_isFullscreen || widget.compact)
                                    ? formatPlaybackSpeed(speed)
                                    : (isNormal
                                        ? '倍速'
                                        : '倍速 ${formatPlaybackSpeed(speed)}');
                                return _CupertinoHudPillButton(
                                  label: label,
                                  highlighted: !isNormal,
                                  onPressed: _pickSpeed,
                                );
                              },
                            ),

                            // Fullscreen toggle button (when !compact)
                            if (!widget.compact) ...<Widget>[
                              const SizedBox(width: 6),
                              _CupertinoHudIconButton(
                                icon: _isFullscreen
                                    ? CupertinoIcons
                                        .arrow_down_right_arrow_up_left
                                    : CupertinoIcons
                                        .arrow_up_left_arrow_down_right,
                                iconSize: 14.5,
                                onPressed: _toggleFullscreen,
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
          ),
        );
      },
    );
  }

  Widget _buildBottomStudyToolbar(QingMeiCupertinoPalette p) {
    final info = widget.playInfo;
    return Container(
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
        children: <Widget>[
          ValueListenableBuilder<({int position, int duration})>(
            valueListenable: _toolbarSecsNotifier,
            builder: (context, progress, _) => Wrap(
              spacing: 6,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                CupertinoButton.tinted(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  minimumSize: Size.zero,
                  onPressed: () => unawaited(seekTo(progress.position - 15)),
                  child: const Text(
                    '-15s',
                    style: TextStyle(fontSize: 12.5),
                  ),
                ),
                CupertinoButton.tinted(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  minimumSize: Size.zero,
                  onPressed: () => unawaited(seekTo(progress.position + 15)),
                  child: const Text(
                    '+15s',
                    style: TextStyle(fontSize: 12.5),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(left: 4),
                  child: Text(
                    '${formatDurationSecs(progress.position)} / ${formatDurationSecs(progress.duration)}',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: p.secondaryLabel,
                      fontFeatures: const <FontFeature>[
                        FontFeature.tabularFigures(),
                      ],
                      decoration: TextDecoration.none,
                    ),
                  ),
                ),
              ],
            ),
          ),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              if (!widget.compact && widget.onInsertTimestamp != null)
                CupertinoButton.tinted(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  minimumSize: Size.zero,
                  onPressed: widget.onInsertTimestamp,
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Icon(CupertinoIcons.clock, size: 13),
                      SizedBox(width: 4),
                      Text('记时间戳', style: TextStyle(fontSize: 12.5)),
                    ],
                  ),
                ),

              // Quality selector button (when >1 quality)
              ListenableBuilder(
                listenable: Listenable.merge(<Listenable>[
                  _session.qualitiesNotifier,
                  _session.activeQualityNotifier,
                ]),
                builder: (context, _) {
                  final qualities = _session.qualitiesNotifier.value;
                  if (qualities.length <= 1) {
                    return const SizedBox.shrink();
                  }
                  final active = _session.activeQualityNotifier.value;
                  return CupertinoButton.tinted(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    minimumSize: Size.zero,
                    onPressed: _pickQuality,
                    child: Text(
                      active?.shortLabel ?? '自动',
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  );
                },
              ),

              // Speed button
              ValueListenableBuilder<double>(
                valueListenable: _session.speedNotifier,
                builder: (context, speed, _) => CupertinoButton.tinted(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  minimumSize: Size.zero,
                  onPressed: _pickSpeed,
                  child: Text(
                    formatPlaybackSpeed(speed),
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),

              // Zero-decode pure audio toggle (available on all playable video lessons)
              if (info.isPlayable &&
                  !(_session.resolvedMedia?.isAudioOnlySource ?? false))
                ValueListenableBuilder<bool>(
                  valueListenable: _session.audioOnlyNotifier,
                  builder: (context, audioOnly, _) => CupertinoButton.tinted(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    minimumSize: Size.zero,
                    onPressed: () => unawaited(_session.toggleAudioOnly()),
                    child: Text(
                      audioOnly ? '视频模式' : '纯音频',
                      style: const TextStyle(fontSize: 12.5),
                    ),
                  ),
                ),

              // Fullscreen button (when !compact)
              if (!widget.compact)
                CupertinoButton.tinted(
                  padding: const EdgeInsets.all(6),
                  minimumSize: Size.zero,
                  onPressed: _toggleFullscreen,
                  child: Icon(
                    _isFullscreen
                        ? CupertinoIcons.fullscreen_exit
                        : CupertinoIcons.fullscreen,
                    size: 15,
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _CupertinoHudIconButton extends StatelessWidget {
  const _CupertinoHudIconButton({
    required this.icon,
    required this.onPressed,
    this.iconSize = 16,
  });

  final IconData icon;
  final VoidCallback onPressed;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    return CupertinoButton(
      padding: const EdgeInsets.all(6),
      minimumSize: Size.zero,
      onPressed: onPressed,
      child: Icon(
        icon,
        size: iconSize,
        color: CupertinoColors.white,
      ),
    );
  }
}

class _CupertinoHudPillButton extends StatelessWidget {
  const _CupertinoHudPillButton({
    required this.label,
    required this.onPressed,
    this.highlighted = false,
  });

  final String label;
  final VoidCallback onPressed;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    return CupertinoButton(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      minimumSize: Size.zero,
      color: highlighted ? const Color(0x380A84FF) : const Color(0x22FFFFFF),
      borderRadius: BorderRadius.circular(8),
      onPressed: onPressed,
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
          color: highlighted ? const Color(0xFF64D2FF) : CupertinoColors.white,
          fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
          decoration: TextDecoration.none,
        ),
      ),
    );
  }
}

/// Custom pure-Cupertino AVKit-style buffered timeline & scrub bar (zero Material `Slider`).
class _CupertinoTimelineScrubber extends StatefulWidget {
  const _CupertinoTimelineScrubber({
    required this.progressListenable,
    required this.previewMsNotifier,
    required this.onScrubStart,
    required this.onScrubCommit,
    required this.onScrubCancel,
  });

  final ValueListenable<LessonPlaybackProgress> progressListenable;
  final ValueNotifier<int?> previewMsNotifier;
  final VoidCallback onScrubStart;
  final ValueChanged<int> onScrubCommit;
  final VoidCallback onScrubCancel;

  @override
  State<_CupertinoTimelineScrubber> createState() =>
      _CupertinoTimelineScrubberState();
}

class _CupertinoTimelineScrubberState
    extends State<_CupertinoTimelineScrubber> {
  bool _hovering = false;
  bool _dragging = false;

  int _msFromLocalDx(double localDx, double width, int durationMs) {
    if (width <= 0 || durationMs <= 0) return 0;
    final fraction = (localDx / width).clamp(0.0, 1.0);
    return (fraction * durationMs).round();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[
        widget.progressListenable,
        widget.previewMsNotifier,
      ]),
      builder: (context, _) {
        final progress = widget.progressListenable.value;
        final previewMs = widget.previewMsNotifier.value;
        final durationMs = progress.durationMs;
        final effectivePosMs = previewMs ?? progress.positionMs;
        final playedFraction = durationMs > 0
            ? (effectivePosMs / durationMs).clamp(0.0, 1.0)
            : 0.0;
        final bufferedFraction = progress.bufferedFraction;

        final displayPosSecs = effectivePosMs ~/ 1000;
        final displayDurSecs = progress.durationSecs;
        final activeTrack = _hovering || _dragging;
        final trackHeight = activeTrack ? 6.0 : 4.0;
        final thumbSize = activeTrack ? 13.0 : 10.5;

        return Row(
          children: <Widget>[
            Text(
              formatDurationSecs(displayPosSecs),
              style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w500,
                color: Color(0xE6FFFFFF),
                fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
                decoration: TextDecoration.none,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final width = constraints.maxWidth;
                  final thumbLeft = width > thumbSize
                      ? playedFraction * (width - thumbSize)
                      : 0.0;

                  return MouseRegion(
                    cursor: SystemMouseCursors.click,
                    onEnter: (_) => setState(() => _hovering = true),
                    onExit: (_) => setState(() => _hovering = false),
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTapDown: (details) {
                        if (durationMs <= 0) return;
                        final ms = _msFromLocalDx(
                          details.localPosition.dx,
                          width,
                          durationMs,
                        );
                        widget.previewMsNotifier.value = null;
                        widget.onScrubCommit(ms ~/ 1000);
                      },
                      onHorizontalDragStart: (details) {
                        if (durationMs <= 0) return;
                        setState(() => _dragging = true);
                        widget.onScrubStart();
                        widget.previewMsNotifier.value = _msFromLocalDx(
                          details.localPosition.dx,
                          width,
                          durationMs,
                        );
                      },
                      onHorizontalDragUpdate: (details) {
                        if (!_dragging || durationMs <= 0) return;
                        widget.previewMsNotifier.value = _msFromLocalDx(
                          details.localPosition.dx,
                          width,
                          durationMs,
                        );
                      },
                      onHorizontalDragEnd: (_) {
                        if (!_dragging) return;
                        final commitMs =
                            widget.previewMsNotifier.value ?? effectivePosMs;
                        setState(() => _dragging = false);
                        widget.previewMsNotifier.value = null;
                        widget.onScrubCommit(commitMs ~/ 1000);
                      },
                      onHorizontalDragCancel: () {
                        if (!_dragging) return;
                        setState(() => _dragging = false);
                        widget.previewMsNotifier.value = null;
                        widget.onScrubCancel();
                      },
                      child: SizedBox(
                        height: 24,
                        child: Stack(
                          alignment: Alignment.centerLeft,
                          children: <Widget>[
                            // Unplayed background rail
                            Container(
                              width: width,
                              height: trackHeight,
                              decoration: BoxDecoration(
                                color: const Color(0x38FFFFFF),
                                borderRadius: BorderRadius.circular(99),
                              ),
                            ),
                            // Buffered range
                            if (bufferedFraction > 0)
                              Container(
                                width: width * bufferedFraction,
                                height: trackHeight,
                                decoration: BoxDecoration(
                                  color: const Color(0x6BFFFFFF),
                                  borderRadius: BorderRadius.circular(99),
                                ),
                              ),
                            // Played / drag-preview range
                            if (playedFraction > 0)
                              Container(
                                width: width * playedFraction,
                                height: trackHeight,
                                decoration: BoxDecoration(
                                  color: const Color(0xFF0A84FF),
                                  borderRadius: BorderRadius.circular(99),
                                ),
                              ),
                            // Thumb knob
                            if (width >= thumbSize)
                              Positioned(
                                left: thumbLeft,
                                child: Container(
                                  width: thumbSize,
                                  height: thumbSize,
                                  decoration: const BoxDecoration(
                                    color: CupertinoColors.white,
                                    shape: BoxShape.circle,
                                    boxShadow: <BoxShadow>[
                                      BoxShadow(
                                        color: Color(0x55000000),
                                        blurRadius: 4,
                                        offset: Offset(0, 1),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(width: 8),
            Text(
              formatDurationSecs(displayDurSecs),
              style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w500,
                color: Color(0xAAFFFFFF),
                fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
                decoration: TextDecoration.none,
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Custom pure-Cupertino compact horizontal volume bar for desktop/tablet HUDs.
class _CupertinoVolumeBar extends StatelessWidget {
  const _CupertinoVolumeBar({
    required this.volume,
    required this.onChanged,
  });

  final double volume;
  final ValueChanged<double> onChanged;

  void _updateFromDx(double dx, double width) {
    if (width <= 0) return;
    final next = ((dx / width).clamp(0.0, 1.0)) * 100.0;
    onChanged(next);
  }

  @override
  Widget build(BuildContext context) {
    const barWidth = 54.0;
    const thumbSize = 9.5;
    final fraction = (volume / 100.0).clamp(0.0, 1.0);
    final thumbLeft = fraction * (barWidth - thumbSize);

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (d) => _updateFromDx(d.localPosition.dx, barWidth),
        onHorizontalDragStart: (d) =>
            _updateFromDx(d.localPosition.dx, barWidth),
        onHorizontalDragUpdate: (d) =>
            _updateFromDx(d.localPosition.dx, barWidth),
        child: SizedBox(
          width: barWidth,
          height: 22,
          child: Stack(
            alignment: Alignment.centerLeft,
            children: <Widget>[
              Container(
                width: barWidth,
                height: 3.5,
                decoration: BoxDecoration(
                  color: const Color(0x38FFFFFF),
                  borderRadius: BorderRadius.circular(99),
                ),
              ),
              if (fraction > 0)
                Container(
                  width: barWidth * fraction,
                  height: 3.5,
                  decoration: BoxDecoration(
                    color: CupertinoColors.white,
                    borderRadius: BorderRadius.circular(99),
                  ),
                ),
              Positioned(
                left: thumbLeft,
                child: Container(
                  width: thumbSize,
                  height: thumbSize,
                  decoration: const BoxDecoration(
                    color: CupertinoColors.white,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
