import 'dart:async';

/// Callback signature emitted by [LessonHeartbeatManager] whenever playback
/// progress should be persisted/synced (every 60s, on pause, lesson switch,
/// completion, or dispose).
typedef LessonPlaybackHeartbeatCallback = void Function({
  required int positionSecs,
  required int durationSecs,
  required double playbackRate,
  required bool isPaused,
  required bool isEnded,
  required int viewTimeMs,
});

/// UI-agnostic 60-second lesson playback heartbeat manager shared by both
/// Material (`LessonPlayerWidget`) and Cupertino (`CupertinoLessonPlayerWidget`).
///
/// Guarantees:
/// - Periodic 60s heartbeats while playing (`isPaused: false, isEnded: false`).
/// - Pause and lesson-switch flush with `isPaused: true, isEnded: false`.
/// - True completion (`onEnded`) emits `isEnded: true`.
/// - Leaving / disposing mid-playback ALWAYS emits `isEnded: false` so the
///   lesson is never falsely marked completed.
class LessonHeartbeatManager {
  LessonHeartbeatManager({
    this.interval = const Duration(seconds: 60),
    this.onHeartbeat,
    int initialPositionSecs = 0,
    int initialDurationSecs = 0,
  })  : _positionSecs = initialPositionSecs,
        _durationSecs = initialDurationSecs;

  final Duration interval;
  LessonPlaybackHeartbeatCallback? onHeartbeat;

  Timer? _timer;
  DateTime? _lastHeartbeatAt;
  bool _isPlaying = false;
  bool _hasStartedPlayback = false;
  bool _disposed = false;
  int _positionSecs;
  int _durationSecs;
  double _playbackRate = 1.0;

  bool get isPlaying => _isPlaying;
  bool get hasStartedPlayback => _hasStartedPlayback;
  int get positionSecs => _positionSecs;
  int get durationSecs => _durationSecs;
  double get playbackRate => _playbackRate;

  void onTimeUpdate({
    required int positionSecs,
    int? durationSecs,
  }) {
    _positionSecs = positionSecs;
    if (durationSecs != null && durationSecs > 0) {
      _durationSecs = durationSecs;
    }
  }

  void onDurationChanged(int durationSecs) {
    if (durationSecs > 0) {
      _durationSecs = durationSecs;
    }
  }

  void onRateChanged(double rate) {
    if (rate > 0) {
      _playbackRate = rate;
    }
  }

  void onPlayingChanged(bool playing) {
    if (_disposed || playing == _isPlaying) return;
    _isPlaying = playing;
    if (playing) {
      _hasStartedPlayback = true;
      _lastHeartbeatAt = DateTime.now();
      _startTimer();
    } else {
      _stopTimer();
      if (_hasStartedPlayback) {
        emitHeartbeat(isPaused: true, isEnded: false);
      }
    }
  }

  void onEnded({
    required int positionSecs,
    int? durationSecs,
  }) {
    if (_disposed) return;
    _stopTimer();
    _isPlaying = false;
    _positionSecs = positionSecs;
    if (durationSecs != null && durationSecs > 0) {
      _durationSecs = durationSecs;
    }
    emitHeartbeat(isPaused: true, isEnded: true);
  }

  /// Flushes the previous lesson heartbeat (if playback had started) and resets
  /// internal counters for the newly selected lesson.
  void switchLesson({
    required int nextPositionSecs,
    required int nextDurationSecs,
    LessonPlaybackHeartbeatCallback? previousCallback,
  }) {
    if (_hasStartedPlayback) {
      emitHeartbeat(
        isPaused: true,
        isEnded: false,
        overrideCallback: previousCallback,
      );
    }
    _stopTimer();
    _positionSecs = nextPositionSecs;
    _durationSecs = nextDurationSecs;
    _isPlaying = false;
    _hasStartedPlayback = false;
    _lastHeartbeatAt = null;
  }

  void emitHeartbeat({
    required bool isPaused,
    required bool isEnded,
    LessonPlaybackHeartbeatCallback? overrideCallback,
  }) {
    final cb = overrideCallback ?? onHeartbeat;
    if (cb == null) return;
    final now = DateTime.now();
    final maxMs = interval.inMilliseconds.clamp(1000, 600000);
    final elapsedMs = _lastHeartbeatAt != null
        ? now.difference(_lastHeartbeatAt!).inMilliseconds.clamp(1000, maxMs)
        : maxMs;
    _lastHeartbeatAt = now;
    cb(
      positionSecs: _positionSecs,
      durationSecs: _durationSecs,
      playbackRate: _playbackRate,
      isPaused: isPaused,
      isEnded: isEnded,
      viewTimeMs: elapsedMs,
    );
  }

  void _startTimer() {
    _timer?.cancel();
    _lastHeartbeatAt ??= DateTime.now();
    _timer = Timer.periodic(interval, (_) {
      if (_disposed || !_isPlaying) return;
      emitHeartbeat(isPaused: false, isEnded: false);
    });
  }

  void _stopTimer() {
    _timer?.cancel();
    _timer = null;
  }

  /// Stops timers and flushes a non-ended exit heartbeat when playback had
  /// progressed, preventing accidental lesson completion on early exit.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    if (_hasStartedPlayback || _positionSecs > 0) {
      emitHeartbeat(isPaused: true, isEnded: false);
    }
    _stopTimer();
  }
}
