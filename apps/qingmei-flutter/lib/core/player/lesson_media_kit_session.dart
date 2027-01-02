import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../controllers/lesson_heartbeat_manager.dart';
import '../models/course_models.dart';
import 'player_models.dart';
import 'tencent_vod_resolver.dart';

/// Shared reactive `media_kit` / `libmpv` playback engine backing both
/// Material 3 (`LessonPlayerWidget`) and Apple HIG (`CupertinoLessonPlayerWidget`).
///
/// Key guarantees:
/// - **Headless `FLUTTER_TEST` safety**: Runs deterministically without loading
///   native `libmpv` DLLs/SOs under `flutter test`, keeping `videoController == null`
///   while preserving full controller/seek/speed/quality/audio-only/heartbeat state.
/// - **`libmpv` hardware & cache tuning**: `64 MiB` forward demuxer cache,
///   `32 MiB` backward cache, `hwdec=auto-safe`, `network-timeout=15`, and
///   automatic HTTP stream reconnect.
/// - **Zero-decode pure audio mode**: Uses dedicated `audioStreamUrl` when
///   available, or switches `VideoTrack.no()` / `VideoTrack.auto()` so `libmpv`
///   halts video decoding completely with zero GPU/CPU overhead.
/// - **Fine-grained `ValueNotifier` telemetry**: Eliminates 60Hz whole-widget
///   `setState` rebuilds while throttling integer-second updates to
///   [LessonHeartbeatManager] and [QingMeiLessonPlayerController].
class LessonMediaKitSession {
  LessonMediaKitSession({
    required LessonPlayInfo playInfo,
    QingMeiLessonPlayerController? controller,
    this.onPositionChanged,
    LessonPlaybackHeartbeatCallback? onHeartbeat,
    TencentVodResolver? resolver,
    int? initialPositionOverrideSecs,
    bool autoInitialize = true,
    bool? forceHeadlessForTest,
    Duration heartbeatInterval = const Duration(seconds: 60),
  })  : _playInfo = playInfo,
        _hasCustomResolver = resolver != null,
        _resolver = resolver ?? TencentVodResolver(),
        _heartbeatManager = LessonHeartbeatManager(
          interval: heartbeatInterval,
          onHeartbeat: onHeartbeat,
          initialPositionSecs:
              _resolveInitialPosSecs(playInfo, initialPositionOverrideSecs),
          initialDurationSecs:
              playInfo.durationSecs > 0 ? playInfo.durationSecs : 0,
        ),
        progressNotifier = ValueNotifier<LessonPlaybackProgress>(
          LessonPlaybackProgress(
            positionMs:
                _resolveInitialPosSecs(playInfo, initialPositionOverrideSecs) *
                    1000,
            durationMs:
                (playInfo.durationSecs > 0 ? playInfo.durationSecs : 0) * 1000,
          ),
        ),
        playingNotifier = ValueNotifier<bool>(false),
        bufferingNotifier = ValueNotifier<bool>(false),
        preparingNotifier = ValueNotifier<bool>(true),
        speedNotifier = ValueNotifier<double>(1.0),
        speedBoostingNotifier = ValueNotifier<bool>(false),
        volumeNotifier = ValueNotifier<double>(100.0),
        mutedNotifier = ValueNotifier<bool>(false),
        audioOnlyNotifier = ValueNotifier<bool>(false),
        qualitiesNotifier =
            ValueNotifier<List<LessonStreamQuality>>(const <LessonStreamQuality>[]),
        activeQualityNotifier = ValueNotifier<LessonStreamQuality?>(null),
        errorNotifier = ValueNotifier<String?>(null) {
    final initialSecs =
        _resolveInitialPosSecs(playInfo, initialPositionOverrideSecs);
    _lastReportedPosSecs = initialSecs;
    _initBackend(forceHeadlessForTest: forceHeadlessForTest);
    bindController(controller);
    if (autoInitialize) {
      unawaited(initialize(initialPositionOverrideSecs: initialSecs));
    }
  }

  static bool get isFlutterTestEnv =>
      !kIsWeb && Platform.environment.containsKey('FLUTTER_TEST');

  static bool get _isSupportedWakelockPlatform =>
      !kIsWeb && (Platform.isWindows || Platform.isAndroid || Platform.isIOS || Platform.isMacOS);

  /// Returns `true` when [a] and [b] refer to the same underlying lesson media
  /// source and do not require tearing down / reloading the active stream.
  static bool isSameMediaSource(LessonPlayInfo a, LessonPlayInfo b) =>
      a.lessonId == b.lessonId &&
      (a.fileId ?? '') == (b.fileId ?? '') &&
      (a.playUrl ?? '') == (b.playUrl ?? '') &&
      (a.audioUrl ?? '') == (b.audioUrl ?? '') &&
      (a.psign ?? '') == (b.psign ?? '');

  static int _resolveInitialPosSecs(LessonPlayInfo info, int? overrideSecs) {
    if (overrideSecs != null && overrideSecs > 0) return overrideSecs;
    return info.lastPlayPosition > 0 ? info.lastPlayPosition : 0;
  }

  LessonPlayInfo _playInfo;
  final bool _hasCustomResolver;
  final TencentVodResolver _resolver;
  final LessonHeartbeatManager _heartbeatManager;

  QingMeiLessonPlayerController? _controller;
  ValueChanged<int>? onPositionChanged;

  Player? _player;
  VideoController? _videoController;
  bool _isHeadless = false;
  bool _disposed = false;
  bool _initialized = false;
  bool _isCompleted = false;
  bool _wakelockEnabled = false;
  bool _suppressVolumeStreamEcho = false;

  int _loadGeneration = 0;
  int _lastReportedPosSecs = 0;
  int? _pendingInitialSeekSecs;
  String? _currentOpenedUrl;
  ResolvedLessonMedia? _resolvedMedia;
  double _lastNonZeroVolume = 100.0;
  double? _preBoostSpeed;

  final List<StreamSubscription<dynamic>> _subscriptions =
      <StreamSubscription<dynamic>>[];

  // Fine-grained reactive state notifiers for 60fps UI bindings.
  final ValueNotifier<LessonPlaybackProgress> progressNotifier;
  final ValueNotifier<bool> playingNotifier;
  final ValueNotifier<bool> bufferingNotifier;
  final ValueNotifier<bool> preparingNotifier;
  final ValueNotifier<double> speedNotifier;
  final ValueNotifier<bool> speedBoostingNotifier;
  final ValueNotifier<double> volumeNotifier;
  final ValueNotifier<bool> mutedNotifier;
  final ValueNotifier<bool> audioOnlyNotifier;
  final ValueNotifier<List<LessonStreamQuality>> qualitiesNotifier;
  final ValueNotifier<LessonStreamQuality?> activeQualityNotifier;
  final ValueNotifier<String?> errorNotifier;

  Player? get player => _player;
  VideoController? get videoController => _videoController;
  bool get isHeadless => _isHeadless;
  bool get isDisposed => _disposed;
  LessonPlayInfo get playInfo => _playInfo;
  LessonHeartbeatManager get heartbeatManager => _heartbeatManager;
  ResolvedLessonMedia? get resolvedMedia => _resolvedMedia;

  int get positionSecs => progressNotifier.value.positionSecs;
  int get durationSecs => progressNotifier.value.durationSecs;

  /// Whether a separate pure-audio stream URL (`audioUrl` or `audioPsign`) is available.
  bool get hasDedicatedAudioStream =>
      (_resolvedMedia?.audioStreamUrl?.isNotEmpty == true) ||
      (_playInfo.audioUrl?.trim().isNotEmpty == true) ||
      (_playInfo.audioPsign?.trim().isNotEmpty == true);

  /// Whether the lesson explicitly advertises or supports pure-audio mode.
  bool get supportsAudioOnly =>
      _playInfo.supportsAudioOnly || hasDedicatedAudioStream;

  set onHeartbeat(LessonPlaybackHeartbeatCallback? callback) {
    _heartbeatManager.onHeartbeat = callback;
  }

  LessonPlaybackHeartbeatCallback? get onHeartbeat =>
      _heartbeatManager.onHeartbeat;

  void _initBackend({required bool? forceHeadlessForTest}) {
    if (forceHeadlessForTest == true ||
        (forceHeadlessForTest == null && isFlutterTestEnv)) {
      _isHeadless = true;
      return;
    }

    try {
      MediaKit.ensureInitialized();
      final player = Player(
        configuration: const PlayerConfiguration(
          title: '青梅',
          bufferSize: 64 * 1024 * 1024,
        ),
      );
      _player = player;
      _videoController = VideoController(
        player,
        configuration: const VideoControllerConfiguration(
          enableHardwareAcceleration: true,
        ),
      );
      unawaited(_configureNativeMpvProperties(player));
      _attachPlayerStreams(player);
    } catch (_) {
      // Gracefully fall back to headless state machine if libmpv is unavailable.
      try {
        unawaited(_player?.dispose());
      } catch (_) {}
      _player = null;
      _videoController = null;
      _isHeadless = true;
    }
  }

  Future<void> _configureNativeMpvProperties(Player player) async {
    final dynamic platform = player.platform;
    if (platform == null) return;

    Future<void> setProp(String key, String value) async {
      try {
        await platform.setProperty(key, value);
      } catch (_) {}
    }

    await setProp('hwdec', 'auto-safe');
    await setProp('demuxer-max-bytes', '67108864');
    await setProp('demuxer-max-back-bytes', '33554432');
    await setProp('network-timeout', '15');
    await setProp(
      'demuxer-lavf-o',
      'reconnect=1,reconnect_streamed=1,reconnect_delay_max=5',
    );
  }

  void _attachPlayerStreams(Player player) {
    _subscriptions.add(
      player.stream.playing.listen((playing) {
        if (_disposed) return;
        if (playing) {
          _isCompleted = false;
        } else if (speedBoostingNotifier.value) {
          unawaited(endSpeedBoost());
        }
        _setNotifier(playingNotifier, playing);
        unawaited(_setWakelock(playing));
        _heartbeatManager.onPlayingChanged(playing);
      }),
    );

    _subscriptions.add(
      player.stream.buffering.listen((buffering) {
        if (_disposed) return;
        _setNotifier(bufferingNotifier, buffering);
      }),
    );

    _subscriptions.add(
      player.stream.position.listen((position) {
        if (_disposed) return;
        final cur = progressNotifier.value;
        final posMs = position.inMilliseconds < 0 ? 0 : position.inMilliseconds;
        // Coalesce sub-frame position updates to ~20Hz (50ms) to avoid excessive
        // scrub-bar repaints while keeping dragging & animations silky smooth.
        if ((posMs - cur.positionMs).abs() >= 50 ||
            (posMs ~/ 1000) != (cur.positionMs ~/ 1000)) {
          _setNotifier(
            progressNotifier,
            cur.copyWith(positionMs: posMs),
          );
        }
        _reportIntegerSecondIfChanged(posMs ~/ 1000);
        _tryApplyOneShotInitialSeekGuard();
      }),
    );

    _subscriptions.add(
      player.stream.duration.listen((duration) {
        if (_disposed) return;
        final durMs = duration.inMilliseconds;
        if (durMs <= 0) return;
        final cur = progressNotifier.value;
        _setNotifier(
          progressNotifier,
          cur.copyWith(durationMs: durMs),
        );
        final durSecs = durMs ~/ 1000;
        if (durSecs > 0) {
          _heartbeatManager.onDurationChanged(durSecs);
        }
        _tryApplyOneShotInitialSeekGuard();
      }),
    );

    _subscriptions.add(
      player.stream.buffer.listen((buffered) {
        if (_disposed) return;
        final bufMs = buffered.inMilliseconds < 0 ? 0 : buffered.inMilliseconds;
        final cur = progressNotifier.value;
        if ((bufMs - cur.bufferedMs).abs() >= 200) {
          _setNotifier(
            progressNotifier,
            cur.copyWith(bufferedMs: bufMs),
          );
        }
      }),
    );

    _subscriptions.add(
      player.stream.rate.listen((rate) {
        if (_disposed || rate <= 0) return;
        if (!speedBoostingNotifier.value &&
            (rate - speedNotifier.value).abs() >= 0.01) {
          _setNotifier(speedNotifier, rate);
        }
        _heartbeatManager.onRateChanged(rate);
      }),
    );

    _subscriptions.add(
      player.stream.volume.listen((vol) {
        if (_disposed || _suppressVolumeStreamEcho) return;
        final clamped = vol.clamp(0.0, 100.0);
        if (clamped > 0) {
          _lastNonZeroVolume = clamped;
          _setNotifier(volumeNotifier, clamped);
          _setNotifier(mutedNotifier, false);
        } else {
          _setNotifier(mutedNotifier, true);
        }
      }),
    );

    _subscriptions.add(
      player.stream.completed.listen((completed) {
        if (_disposed || !completed) return;
        _isCompleted = true;
        if (speedBoostingNotifier.value) {
          unawaited(endSpeedBoost());
        }
        _setNotifier(playingNotifier, false);
        _setNotifier(bufferingNotifier, false);
        unawaited(_setWakelock(false));
        final cur = progressNotifier.value;
        final endPosSecs = cur.durationSecs > 0
            ? cur.durationSecs
            : cur.positionSecs;
        _heartbeatManager.onEnded(
          positionSecs: endPosSecs,
          durationSecs: cur.durationSecs > 0 ? cur.durationSecs : null,
        );
      }),
    );

    _subscriptions.add(
      player.stream.error.listen((rawError) {
        if (_disposed) return;
        final trimmed = rawError.trim();
        if (trimmed.isEmpty) return;
        // Ignore benign non-fatal libmpv log noise when already actively playing.
        if (playingNotifier.value &&
            !trimmed.toLowerCase().contains('failed') &&
            !trimmed.toLowerCase().contains('error')) {
          return;
        }
        _setNotifier(bufferingNotifier, false);
        _setNotifier(preparingNotifier, false);
        _setNotifier(errorNotifier, _humanizeMpvError(trimmed));
      }),
    );
  }

  static String _humanizeMpvError(String raw) {
    final lower = raw.toLowerCase();
    if (lower.contains('403') || lower.contains('forbidden')) {
      return '视频访问鉴权已过期或被拒绝，请点击重试';
    }
    if (lower.contains('404') || lower.contains('not found')) {
      return '课程音视频资源不存在或已下架';
    }
    if (lower.contains('timed out') ||
        lower.contains('timeout') ||
        lower.contains('tcp:') ||
        lower.contains('tls')) {
      return '网络连接不稳定，音视频流加载失败，请检查网络后重试';
    }
    return '音视频加载异常：$raw';
  }

  void _tryApplyOneShotInitialSeekGuard() {
    final targetSecs = _pendingInitialSeekSecs;
    final player = _player;
    if (targetSecs == null || player == null || _disposed) return;

    final durSecs = progressNotifier.value.durationSecs;
    if (durSecs <= 0) return;

    _pendingInitialSeekSecs = null;
    final clamped = targetSecs.clamp(0, durSecs);
    if (clamped <= 0) return;

    final currentActualSecs = player.state.position.inSeconds;
    if ((currentActualSecs - clamped).abs() > 2) {
      unawaited(
        player.seek(Duration(seconds: clamped)).catchError((_) {}),
      );
    }
  }

  void _reportIntegerSecondIfChanged(int posSecs, {bool force = false}) {
    if (_disposed) return;
    final clamped = posSecs < 0 ? 0 : posSecs;
    if (!force && clamped == _lastReportedPosSecs) return;
    _lastReportedPosSecs = clamped;
    _controller?.currentPositionSecs = clamped;
    final durSecs = durationSecs;
    _heartbeatManager.onTimeUpdate(
      positionSecs: clamped,
      durationSecs: durSecs > 0 ? durSecs : null,
    );
    onPositionChanged?.call(clamped);
  }

  /// Binds (or re-binds) an external [QingMeiLessonPlayerController] safely.
  void bindController(QingMeiLessonPlayerController? nextController) {
    if (identical(_controller, nextController)) return;
    _controller?.detach(owner: this);
    _controller = nextController;
    if (nextController != null) {
      nextController.currentPositionSecs = positionSecs;
      nextController.attach(
        owner: this,
        onSeek: seekTo,
        onPause: pause,
        onPlay: play,
        onTogglePlay: togglePlay,
        onSetRate: setSpeed,
      );
    }
  }

  /// Resolves the active [playInfo] and opens the initial stream.
  Future<void> initialize({int? initialPositionOverrideSecs}) async {
    if (_disposed) return;
    if (_initialized && errorNotifier.value == null) return;
    _initialized = true;
    final resumeSecs =
        _resolveInitialPosSecs(_playInfo, initialPositionOverrideSecs);
    await _loadCurrentPlayInfo(resumeSecs: resumeSecs, autoPlay: true);
  }

  /// Switches to a new [LessonPlayInfo] within the same session (preserving the
  /// underlying native `Player` & `VideoController` texture without flicker).
  Future<void> switchPlayInfo(
    LessonPlayInfo nextInfo, {
    LessonPlaybackHeartbeatCallback? previousHeartbeatCallback,
    int? startPositionOverrideSecs,
  }) async {
    if (_disposed) return;
    final nextPosSecs =
        _resolveInitialPosSecs(nextInfo, startPositionOverrideSecs);
    final nextDurSecs = nextInfo.durationSecs > 0 ? nextInfo.durationSecs : 0;

    _preBoostSpeed = null;
    _setNotifier(speedBoostingNotifier, false);

    _heartbeatManager.switchLesson(
      nextPositionSecs: nextPosSecs,
      nextDurationSecs: nextDurSecs,
      previousCallback: previousHeartbeatCallback,
    );

    _playInfo = nextInfo;
    _resolvedMedia = null;
    _currentOpenedUrl = null;
    _pendingInitialSeekSecs = null;
    _isCompleted = false;
    _lastReportedPosSecs = nextPosSecs;
    _controller?.currentPositionSecs = nextPosSecs;

    _setNotifier(audioOnlyNotifier, false);
    _setNotifier(playingNotifier, false);
    _setNotifier(bufferingNotifier, false);
    _setNotifier(errorNotifier, null);
    _setNotifier(qualitiesNotifier, const <LessonStreamQuality>[]);
    _setNotifier(activeQualityNotifier, null);
    _setNotifier(
      progressNotifier,
      LessonPlaybackProgress(
        positionMs: nextPosSecs * 1000,
        durationMs: nextDurSecs * 1000,
      ),
    );

    unawaited(_setWakelock(false));
    if (!_isHeadless && _player != null) {
      try {
        await _player!.stop();
      } catch (_) {}
    }

    await _loadCurrentPlayInfo(resumeSecs: nextPosSecs, autoPlay: true);
  }

  /// Retries resolving and opening the current lesson after a network/stream error.
  Future<void> retry() async {
    if (_disposed) return;
    final resumeSecs =
        positionSecs > 0 ? positionSecs : _resolveInitialPosSecs(_playInfo, null);
    _setNotifier(errorNotifier, null);
    await _loadCurrentPlayInfo(resumeSecs: resumeSecs, autoPlay: true);
  }

  Future<void> _loadCurrentPlayInfo({
    required int resumeSecs,
    required bool autoPlay,
  }) async {
    final generation = ++_loadGeneration;

    if (!_playInfo.isPlayable) {
      _setNotifier(preparingNotifier, false);
      _setNotifier(bufferingNotifier, false);
      _setNotifier(playingNotifier, false);
      _setNotifier(errorNotifier, '暂无可播放的视频源');
      return;
    }

    _setNotifier(preparingNotifier, true);
    _setNotifier(errorNotifier, null);

    ResolvedLessonMedia resolved;
    try {
      if (_isHeadless && !_hasCustomResolver) {
        resolved = TencentVodResolver.headlessFallback(_playInfo);
      } else {
        resolved = await _resolver.resolve(_playInfo);
      }
    } catch (e) {
      if (_disposed || generation != _loadGeneration) return;
      _setNotifier(preparingNotifier, false);
      _setNotifier(bufferingNotifier, false);
      _setNotifier(playingNotifier, false);
      _setNotifier(
        errorNotifier,
        e is TencentVodResolveException ? e.message : '课程视频解析失败：$e',
      );
      return;
    }

    if (_disposed || generation != _loadGeneration) return;

    _resolvedMedia = resolved;
    _setNotifier(qualitiesNotifier, resolved.qualities);
    _setNotifier(activeQualityNotifier, resolved.defaultQuality);
    if (resolved.isAudioOnlySource) {
      _setNotifier(audioOnlyNotifier, true);
    }

    final effectiveDurSecs = (resolved.durationSecs != null &&
            resolved.durationSecs! > 0)
        ? resolved.durationSecs!
        : (_playInfo.durationSecs > 0 ? _playInfo.durationSecs : durationSecs);
    final clampedResume = effectiveDurSecs > 0
        ? resumeSecs.clamp(0, effectiveDurSecs)
        : (resumeSecs < 0 ? 0 : resumeSecs);

    _setNotifier(
      progressNotifier,
      progressNotifier.value.copyWith(
        positionMs: clampedResume * 1000,
        durationMs: effectiveDurSecs * 1000,
      ),
    );
    if (effectiveDurSecs > 0) {
      _heartbeatManager.onDurationChanged(effectiveDurSecs);
    }
    _heartbeatManager.onTimeUpdate(
      positionSecs: clampedResume,
      durationSecs: effectiveDurSecs > 0 ? effectiveDurSecs : null,
    );
    _controller?.currentPositionSecs = clampedResume;
    _lastReportedPosSecs = clampedResume;

    if (_isHeadless || _player == null) {
      _setNotifier(preparingNotifier, false);
      _setNotifier(bufferingNotifier, false);
      return;
    }

    final useDedicatedAudio = audioOnlyNotifier.value &&
        resolved.audioStreamUrl != null &&
        resolved.audioStreamUrl!.isNotEmpty;
    final targetUrl =
        useDedicatedAudio ? resolved.audioStreamUrl! : resolved.primaryUrl;

    await _openNativeStream(
      url: targetUrl,
      headers: resolved.httpHeaders,
      resumeSecs: clampedResume,
      play: autoPlay,
      generation: generation,
    );
  }

  Future<void> _openNativeStream({
    required String url,
    required Map<String, String> headers,
    required int resumeSecs,
    required bool play,
    required int generation,
  }) async {
    final player = _player;
    if (player == null || _disposed || generation != _loadGeneration) return;

    _currentOpenedUrl = url;
    _pendingInitialSeekSecs = resumeSecs > 0 ? resumeSecs : null;
    _setNotifier(bufferingNotifier, true);

    try {
      await player.open(
        Media(
          url,
          httpHeaders: headers,
          start: resumeSecs > 0 ? Duration(seconds: resumeSecs) : null,
        ),
        play: play,
      );
      if (_disposed || generation != _loadGeneration) return;

      // Apply current video-track policy (zero-decode when pure audio is active).
      await player.setVideoTrack(
        audioOnlyNotifier.value ? VideoTrack.no() : VideoTrack.auto(),
      );

      final currentRate = speedBoostingNotifier.value
          ? speedNotifier.value
          : (_preBoostSpeed ?? speedNotifier.value);
      if ((currentRate - 1.0).abs() >= 0.01) {
        await player.setRate(currentRate);
      }

      final effectiveVol = mutedNotifier.value ? 0.0 : volumeNotifier.value;
      if ((effectiveVol - 100.0).abs() >= 0.1 || mutedNotifier.value) {
        _suppressVolumeStreamEcho = true;
        try {
          await player.setVolume(effectiveVol);
        } finally {
          _suppressVolumeStreamEcho = false;
        }
      }

      _setNotifier(preparingNotifier, false);
    } catch (e) {
      if (_disposed || generation != _loadGeneration) return;
      _setNotifier(preparingNotifier, false);
      _setNotifier(bufferingNotifier, false);
      _setNotifier(errorNotifier, '播放器打开媒体流失败：$e');
    }
  }

  Future<void> play() async {
    if (_disposed || !_playInfo.isPlayable) return;
    if (_isCompleted && durationSecs > 0 && positionSecs >= durationSecs) {
      _isCompleted = false;
      await seekTo(0);
    }
    if (_isHeadless || _player == null) {
      _setNotifier(playingNotifier, true);
      _heartbeatManager.onPlayingChanged(true);
      return;
    }
    try {
      await _player!.play();
    } catch (_) {}
  }

  Future<void> pause() async {
    if (_disposed) return;
    if (speedBoostingNotifier.value) {
      await endSpeedBoost();
    }
    if (_isHeadless || _player == null) {
      _setNotifier(playingNotifier, false);
      _heartbeatManager.onPlayingChanged(false);
      return;
    }
    try {
      await _player!.pause();
    } catch (_) {}
  }

  Future<void> togglePlay() => playingNotifier.value ? pause() : play();

  Future<void> playOrPause() => togglePlay();

  Future<void> seekBy(int deltaSeconds) => seekTo(positionSecs + deltaSeconds);

  Future<void> seekTo(int seconds) async {
    if (_disposed) return;
    final maxSecs = durationSecs > 0 ? durationSecs : 86400;
    final targetSecs = seconds.clamp(0, maxSecs);
    _pendingInitialSeekSecs = null;
    if (targetSecs < maxSecs) {
      _isCompleted = false;
    }

    _setNotifier(
      progressNotifier,
      progressNotifier.value.copyWith(positionMs: targetSecs * 1000),
    );
    _reportIntegerSecondIfChanged(targetSecs, force: true);

    if (!_isHeadless && _player != null) {
      try {
        await _player!.seek(Duration(seconds: targetSecs));
      } catch (_) {}
    }
  }

  Future<void> setSpeed(double rate) async {
    if (_disposed || rate <= 0) return;
    final clamped = rate.clamp(0.25, 4.0);
    if (speedBoostingNotifier.value) {
      _preBoostSpeed = clamped;
      return;
    }
    _setNotifier(speedNotifier, clamped);
    _heartbeatManager.onRateChanged(clamped);
    if (!_isHeadless && _player != null) {
      try {
        await _player!.setRate(clamped);
      } catch (_) {}
    }
  }

  /// Activates temporary press-and-hold speed boost (default `2.0x`), saving
  /// the user's prior speed to restore on [endSpeedBoost].
  Future<void> startSpeedBoost([double boostRate = 2.0]) async {
    if (_disposed || speedBoostingNotifier.value) return;
    _preBoostSpeed = speedNotifier.value;
    _setNotifier(speedBoostingNotifier, true);
    _setNotifier(speedNotifier, boostRate);
    _heartbeatManager.onRateChanged(boostRate);
    if (!_isHeadless && _player != null) {
      try {
        await _player!.setRate(boostRate);
      } catch (_) {}
    }
  }

  /// Restores the playback speed that was active prior to [startSpeedBoost].
  Future<void> endSpeedBoost() async {
    if (_disposed || !speedBoostingNotifier.value) return;
    final restore = _preBoostSpeed ?? 1.0;
    _preBoostSpeed = null;
    _setNotifier(speedBoostingNotifier, false);
    _setNotifier(speedNotifier, restore);
    _heartbeatManager.onRateChanged(restore);
    if (!_isHeadless && _player != null) {
      try {
        await _player!.setRate(restore);
      } catch (_) {}
    }
  }

  Future<void> setVolume(double volume) async {
    if (_disposed) return;
    final clamped = volume.clamp(0.0, 100.0);
    if (clamped > 0) {
      _lastNonZeroVolume = clamped;
    }
    _setNotifier(volumeNotifier, clamped);
    _setNotifier(mutedNotifier, clamped == 0.0);
    if (!_isHeadless && _player != null) {
      _suppressVolumeStreamEcho = true;
      try {
        await _player!.setVolume(clamped);
      } catch (_) {
      } finally {
        _suppressVolumeStreamEcho = false;
      }
    }
  }

  Future<void> adjustVolume(double delta) =>
      setVolume(volumeNotifier.value + delta);

  Future<void> setMuted(bool muted) async {
    if (_disposed) return;
    if (muted) {
      if (volumeNotifier.value > 0) {
        _lastNonZeroVolume = volumeNotifier.value;
      }
      _setNotifier(mutedNotifier, true);
      if (!_isHeadless && _player != null) {
        _suppressVolumeStreamEcho = true;
        try {
          await _player!.setVolume(0.0);
        } catch (_) {
        } finally {
          _suppressVolumeStreamEcho = false;
        }
      }
    } else {
      final restore = _lastNonZeroVolume > 0 ? _lastNonZeroVolume : 100.0;
      _setNotifier(mutedNotifier, false);
      _setNotifier(volumeNotifier, restore);
      if (!_isHeadless && _player != null) {
        _suppressVolumeStreamEcho = true;
        try {
          await _player!.setVolume(restore);
        } catch (_) {
        } finally {
          _suppressVolumeStreamEcho = false;
        }
      }
    }
  }

  Future<void> toggleMute() => setMuted(!mutedNotifier.value);

  /// Toggles zero-decode pure audio mode.
  Future<void> toggleAudioOnly() => setAudioOnly(!audioOnlyNotifier.value);

  /// Switches between zero-decode pure audio mode and video mode while
  /// preserving exact playback position, speed, and playing/paused state.
  Future<void> setAudioOnly(bool enabled) async {
    if (_disposed || audioOnlyNotifier.value == enabled) return;
    final resolved = _resolvedMedia;
    if (!enabled && resolved != null && resolved.isAudioOnlySource) {
      // Underlying asset only has an audio stream.
      return;
    }

    _setNotifier(audioOnlyNotifier, enabled);
    if (_isHeadless || _player == null || resolved == null) return;

    final dedicatedAudio = resolved.audioStreamUrl;
    final resumeSecs = positionSecs;
    final shouldPlay = playingNotifier.value;

    if (dedicatedAudio != null && dedicatedAudio.isNotEmpty) {
      final targetUrl = enabled
          ? dedicatedAudio
          : (activeQualityNotifier.value ?? resolved.defaultQuality).url;
      if (targetUrl != _currentOpenedUrl) {
        await _openNativeStream(
          url: targetUrl,
          headers: resolved.httpHeaders,
          resumeSecs: resumeSecs,
          play: shouldPlay,
          generation: ++_loadGeneration,
        );
        return;
      }
    }

    // Muxed video stream: toggle libmpv video decoding directly with zero re-open!
    try {
      await _player!.setVideoTrack(
        enabled ? VideoTrack.no() : VideoTrack.auto(),
      );
    } catch (_) {}
  }

  /// Seamlessly switches stream clarity to [quality] at the exact current
  /// playback position, preserving speed and play/pause state.
  Future<void> selectQuality(LessonStreamQuality quality) async {
    if (_disposed) return;
    if (activeQualityNotifier.value == quality && errorNotifier.value == null) {
      return;
    }

    _setNotifier(activeQualityNotifier, quality);
    final resolved = _resolvedMedia;
    if (_isHeadless || _player == null || resolved == null) return;

    // If currently listening to a dedicated audio-only URL, defer opening the
    // new video quality until returning to video mode.
    if (audioOnlyNotifier.value &&
        resolved.audioStreamUrl != null &&
        resolved.audioStreamUrl == _currentOpenedUrl) {
      return;
    }

    // When qualities represent variants inside the same open HLS master m3u8,
    // prefer instant in-demuxer VideoTrack selection when tracks are exposed.
    if (quality.url == _currentOpenedUrl && !audioOnlyNotifier.value) {
      try {
        if (quality.isAuto) {
          await _player!.setVideoTrack(VideoTrack.auto());
          return;
        }
        final tracks = _player!.state.tracks.video
            .where((t) => t.id != 'auto' && t.id != 'no')
            .toList();
        if (tracks.isNotEmpty) {
          VideoTrack? matched;
          if (quality.height > 0) {
            for (final t in tracks) {
              if (t.h == quality.height || t.w == quality.height) {
                matched = t;
                break;
              }
            }
          }
          if (matched != null) {
            await _player!.setVideoTrack(matched);
            return;
          }
        }
      } catch (_) {}
    }

    await _openNativeStream(
      url: quality.url,
      headers: resolved.httpHeaders,
      resumeSecs: positionSecs,
      play: playingNotifier.value,
      generation: ++_loadGeneration,
    );
  }

  Future<void> _setWakelock(bool enable) async {
    if (isFlutterTestEnv || !_isSupportedWakelockPlatform) return;
    if (_wakelockEnabled == enable) return;
    _wakelockEnabled = enable;
    try {
      if (enable) {
        await WakelockPlus.enable();
      } else {
        await WakelockPlus.disable();
      }
    } catch (_) {}
  }

  void _setNotifier<T>(ValueNotifier<T> notifier, T next) {
    if (_disposed || notifier.value == next) return;
    notifier.value = next;
  }

  /// Synchronously tears down subscriptions, flushes exit heartbeat, detaches
  /// controller, releases wakelock, disposes native `Player`, and disposes all
  /// `ValueNotifier`s safely.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _loadGeneration++;

    for (final sub in _subscriptions) {
      unawaited(sub.cancel());
    }
    _subscriptions.clear();

    _heartbeatManager.dispose();
    _controller?.detach(owner: this);
    _controller = null;

    if (_wakelockEnabled) {
      _wakelockEnabled = false;
      if (!isFlutterTestEnv && _isSupportedWakelockPlatform) {
        try {
          unawaited(WakelockPlus.disable());
        } catch (_) {}
      }
    }

    final player = _player;
    _player = null;
    _videoController = null;
    if (player != null) {
      try {
        unawaited(player.dispose());
      } catch (_) {}
    }

    progressNotifier.dispose();
    playingNotifier.dispose();
    bufferingNotifier.dispose();
    preparingNotifier.dispose();
    speedNotifier.dispose();
    speedBoostingNotifier.dispose();
    volumeNotifier.dispose();
    mutedNotifier.dispose();
    audioOnlyNotifier.dispose();
    qualitiesNotifier.dispose();
    activeQualityNotifier.dispose();
    errorNotifier.dispose();
  }
}
