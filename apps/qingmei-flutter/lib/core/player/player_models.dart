/// Shared UI-agnostic playback models, controller, and speed utilities for
/// QingMei's `media_kit` player engine.
///
/// NOTE: Kept strictly free of `package:flutter/material.dart` and `material_ui`
/// so both Material 3 and pure Cupertino surfaces share identical primitives.
library;

/// Standard playback rate presets offered in both Material and Cupertino HUDs.
const List<double> kLessonPlaybackSpeeds = <double>[
  0.5,
  0.75,
  1.0,
  1.25,
  1.5,
  1.75,
  2.0,
];

/// Formats a playback rate cleanly (e.g. `1.0` -> `'1.0x'`, `1.25` -> `'1.25x'`).
String formatPlaybackSpeed(double speed) {
  final rounded2 = (speed * 100).round() / 100.0;
  if ((rounded2 - rounded2.roundToDouble()).abs() < 0.001) {
    return '${rounded2.toStringAsFixed(1)}x';
  }
  final twoDec = rounded2.toStringAsFixed(2);
  if (twoDec.endsWith('0')) {
    return '${twoDec.substring(0, twoDec.length - 1)}x';
  }
  return '${twoDec}x';
}

/// Controller exposed to `LessonPlayerPage` and `CupertinoLessonPlayerPage` so
/// AI knowledge timestamps, study notes, and external shortcuts can control
/// playback across both Material and Cupertino player widgets.
class QingMeiLessonPlayerController {
  Object? _owner;
  Future<void> Function(int seconds)? _seekCallback;
  Future<void> Function()? _pauseCallback;
  Future<void> Function()? _playCallback;
  Future<void> Function()? _togglePlayCallback;
  Future<void> Function(double rate)? _setRateCallback;

  int currentPositionSecs = 0;

  bool get isAttached =>
      _seekCallback != null ||
      _pauseCallback != null ||
      _playCallback != null ||
      _togglePlayCallback != null ||
      _setRateCallback != null;

  /// Attaches player callbacks (used by `LessonMediaKitSession` as well as
  /// Material and Cupertino player widgets).
  void attach({
    Object? owner,
    Future<void> Function(int seconds)? onSeek,
    Future<void> Function()? onPause,
    Future<void> Function()? onPlay,
    Future<void> Function()? onTogglePlay,
    Future<void> Function(double rate)? onSetRate,
  }) {
    _owner = owner;
    _seekCallback = onSeek;
    _pauseCallback = onPause;
    _playCallback = onPlay;
    _togglePlayCallback = onTogglePlay;
    _setRateCallback = onSetRate;
  }

  /// Detaches previously attached callbacks safely without clobbering a newly
  /// attached session/widget instance.
  ///
  /// - When called with no arguments (`detach()`), clears all callbacks.
  /// - When [owner] is supplied, clears callbacks only if [owner] matches the
  ///   currently attached owner.
  /// - When specific callbacks ([onSeek], [onPause], etc.) are supplied, clears
  ///   only matching `identical` callbacks.
  void detach({
    Object? owner,
    Future<void> Function(int seconds)? onSeek,
    Future<void> Function()? onPause,
    Future<void> Function()? onPlay,
    Future<void> Function()? onTogglePlay,
    Future<void> Function(double rate)? onSetRate,
  }) {
    final clearAll = owner == null &&
        onSeek == null &&
        onPause == null &&
        onPlay == null &&
        onTogglePlay == null &&
        onSetRate == null;
    if (clearAll) {
      _clearAll();
      return;
    }

    if (owner != null) {
      if (identical(_owner, owner)) {
        _clearAll();
      }
      return;
    }

    if (onSeek != null && identical(_seekCallback, onSeek)) {
      _seekCallback = null;
    }
    if (onPause != null && identical(_pauseCallback, onPause)) {
      _pauseCallback = null;
    }
    if (onPlay != null && identical(_playCallback, onPlay)) {
      _playCallback = null;
    }
    if (onTogglePlay != null && identical(_togglePlayCallback, onTogglePlay)) {
      _togglePlayCallback = null;
    }
    if (onSetRate != null && identical(_setRateCallback, onSetRate)) {
      _setRateCallback = null;
    }
    if (!isAttached) {
      _owner = null;
    }
  }

  void _clearAll() {
    _owner = null;
    _seekCallback = null;
    _pauseCallback = null;
    _playCallback = null;
    _togglePlayCallback = null;
    _setRateCallback = null;
  }

  Future<void> seekTo(int seconds) async {
    final clamped = seconds < 0 ? 0 : seconds;
    currentPositionSecs = clamped;
    final cb = _seekCallback;
    if (cb != null) {
      await cb(clamped);
    }
  }

  Future<void> pause() async {
    final cb = _pauseCallback;
    if (cb != null) {
      await cb();
    }
  }

  Future<void> play() async {
    final cb = _playCallback;
    if (cb != null) {
      await cb();
    }
  }

  Future<void> togglePlay() async {
    final cb = _togglePlayCallback;
    if (cb != null) {
      await cb();
    }
  }

  Future<void> setRate(double rate) async {
    final cb = _setRateCallback;
    if (cb != null) {
      await cb(rate);
    }
  }
}

/// Represents a selectable video/audio stream clarity option (e.g. `自动`,
/// `1080P 超清`, `720P 高清`, `540P 标清`, `360P 流畅`).
class LessonStreamQuality {
  const LessonStreamQuality({
    required this.id,
    required this.label,
    required this.url,
    this.width = 0,
    this.height = 0,
    this.bitrate = 0,
    this.isAuto = false,
  });

  final String id;
  final String label;
  final String url;
  final int width;
  final int height;
  final int bitrate;
  final bool isAuto;

  /// Compact badge label for narrow HUD/toolbar pills (e.g. `'自动'`, `'1080P'`).
  String get shortLabel {
    if (isAuto) return '自动';
    final spaceIdx = label.indexOf(' ');
    return spaceIdx > 0 ? label.substring(0, spaceIdx) : label;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is LessonStreamQuality &&
          other.id == id &&
          other.label == label &&
          other.url == url &&
          other.width == width &&
          other.height == height &&
          other.bitrate == bitrate &&
          other.isAuto == isAuto);

  @override
  int get hashCode => Object.hash(
        id,
        label,
        url,
        width,
        height,
        bitrate,
        isAuto,
      );

  @override
  String toString() =>
      'LessonStreamQuality(id: $id, label: $label, ${width}x$height, bitrate: $bitrate)';
}

/// Structured result produced by `TencentVodResolver` for `LessonMediaKitSession`.
class ResolvedLessonMedia {
  const ResolvedLessonMedia({
    required this.qualities,
    required this.defaultQuality,
    this.audioStreamUrl,
    this.httpHeaders = const <String, String>{},
    this.durationSecs,
    this.isAudioOnlySource = false,
  });

  final List<LessonStreamQuality> qualities;
  final LessonStreamQuality defaultQuality;
  final String? audioStreamUrl;
  final Map<String, String> httpHeaders;
  final int? durationSecs;
  final bool isAudioOnlySource;

  String get primaryUrl => defaultQuality.url;
}

/// Immutable playback timeline snapshot exposed by
/// `LessonMediaKitSession.progressNotifier` for 60fps scrub bars without
/// rebuilding entire player trees.
class LessonPlaybackProgress {
  const LessonPlaybackProgress({
    this.positionMs = 0,
    this.durationMs = 0,
    this.bufferedMs = 0,
  });

  final int positionMs;
  final int durationMs;
  final int bufferedMs;

  int get positionSecs => positionMs ~/ 1000;
  int get durationSecs => durationMs ~/ 1000;
  int get bufferedSecs => bufferedMs ~/ 1000;

  double get fraction =>
      durationMs > 0 ? (positionMs / durationMs).clamp(0.0, 1.0) : 0.0;

  double get bufferedFraction =>
      durationMs > 0 ? (bufferedMs / durationMs).clamp(0.0, 1.0) : 0.0;

  LessonPlaybackProgress copyWith({
    int? positionMs,
    int? durationMs,
    int? bufferedMs,
  }) =>
      LessonPlaybackProgress(
        positionMs: positionMs ?? this.positionMs,
        durationMs: durationMs ?? this.durationMs,
        bufferedMs: bufferedMs ?? this.bufferedMs,
      );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is LessonPlaybackProgress &&
          other.positionMs == positionMs &&
          other.durationMs == durationMs &&
          other.bufferedMs == bufferedMs);

  @override
  int get hashCode => Object.hash(positionMs, durationMs, bufferedMs);
}
