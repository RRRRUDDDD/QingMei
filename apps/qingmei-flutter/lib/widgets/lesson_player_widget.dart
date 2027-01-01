import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:window_manager/window_manager.dart';

import '../core/controllers/controllers.dart';
import '../core/models/course_models.dart';
import '../core/state/app_providers.dart';
import '../core/theme/qingmei_theme.dart';
import '../core/utils/formatters.dart';
import '../core/webview/webview_env.dart';

/// Controller exposed to `LessonPlayerPage` and `CupertinoLessonPlayerPage` so
/// AI knowledge timestamps & notes can seek or pause playback across both UI styles.
class QingMeiLessonPlayerController {
  Future<void> Function(int seconds)? _seekCallback;
  Future<void> Function()? _pauseCallback;
  int currentPositionSecs = 0;

  /// Attaches player callbacks (used by both Material and Cupertino player widgets).
  void attach({
    Future<void> Function(int seconds)? onSeek,
    Future<void> Function()? onPause,
  }) {
    _seekCallback = onSeek;
    _pauseCallback = onPause;
  }

  /// Detaches previously attached callbacks. When [onSeek]/[onPause] are supplied,
  /// only clears matching callbacks so a disposing older player never clobbers a
  /// newly attached player instance.
  void detach({
    Future<void> Function(int seconds)? onSeek,
    Future<void> Function()? onPause,
  }) {
    if (onSeek == null || identical(_seekCallback, onSeek)) {
      _seekCallback = null;
    }
    if (onPause == null || identical(_pauseCallback, onPause)) {
      _pauseCallback = null;
    }
  }

  Future<void> seekTo(int seconds) async {
    currentPositionSecs = seconds;
    if (_seekCallback != null) {
      await _seekCallback!(seconds);
    }
  }

  Future<void> pause() async {
    if (_pauseCallback != null) {
      await _pauseCallback!();
    }
  }
}

/// Builds the self-contained HTML hosted inside `InAppWebView` for both:
/// - Encrypted Tencent Cloud VOD (`fileID + appID + t/us/sign + psign + v_cube.license` + watermark)
///   rendered strictly via the official TCPlayer v5.1.0 SDK (zero DRM bypass).
/// - Direct stream URLs (`playUrl` / `audioUrl`: MP4 / HLS `.m3u8` / MP3) rendered via native
///   HTML5 `<video>` (+ lazy `hls.js` fallback when browser lacks native HLS support).
///
/// The player renders a single clean in-frame control bar (seekbar, play/pause, speed, quality,
/// volume, fullscreen) plus desktop keyboard shortcuts (`Space`, `←/→`, `F`, `M`), while syncing
/// playback telemetry back to Flutter via `window.flutter_inappwebview.callHandler('QingMeiPlayer', ...)`.
String buildLessonPlayerHtml(
  LessonPlayInfo info, {
  bool audioOnly = false,
  int startPositionSecs = 0,
}) {
  const speeds = [0.75, 1.0, 1.25, 1.5, 2.0];
  final resumeSecs = startPositionSecs > 0
      ? startPositionSecs
      : (info.lastPlayPosition > 0 ? info.lastPlayPosition : 0);

  final appIdRaw = info.videoSign?.appId.isNotEmpty == true
      ? info.videoSign!.appId
      : (info.appId ?? '1256142582');
  final dynamic appIdVal = int.tryParse(appIdRaw) ?? appIdRaw;
  final fileId = info.fileId ?? '';
  final videoPsign = info.psign ?? '';
  final audioPsign = info.audioPsign ?? '';
  final licenseUrl = (info.licenseUrl?.isNotEmpty == true)
      ? info.licenseUrl!
      : 'https://license.vod2.myqcloud.com/license/v2/1256142582_1/v_cube.license';

  final watermark = info.waterMarkDto?.text ??
      (info.waterMarkDto?.phone?.isNotEmpty == true
          ? '用户${info.waterMarkDto!.phone}'
          : '');
  final showSelfWatermark =
      (info.waterMarkDto?.waterSelfMark ?? false) &&
      info.saleModel != 0 &&
      watermark.isNotEmpty;
  final showThirdWatermark =
      (info.waterMarkDto?.waterThirdMark ?? false) &&
      info.saleModel != 0 &&
      watermark.isNotEmpty;

  final config = <String, dynamic>{
    'mode': info.isDirectStream ? 'direct' : 'tcplayer',
    'title': info.title,
    'audioOnly': audioOnly,
    'startTime': resumeSecs,
    'speeds': speeds,
    'playUrl': info.playUrl ?? '',
    'audioUrl': info.audioUrl ?? '',
    'tc': {
      'appID': appIdVal,
      'fileID': fileId,
      if (info.videoSign?.t.isNotEmpty == true) 't': info.videoSign!.t,
      if (info.videoSign?.us.isNotEmpty == true) 'us': info.videoSign!.us,
      'videoPsign': videoPsign,
      'audioPsign': audioPsign,
      if (info.videoSign?.sign.isNotEmpty == true) 'sign': info.videoSign!.sign,
      'licenseUrl': licenseUrl,
      'showThirdWatermark': showThirdWatermark,
      'watermark': watermark,
    },
  };

  final cfgJson = jsonEncode(config).replaceAll('</', '<\\/');
  final escapedTitle = const HtmlEscape().convert(
    info.title.isEmpty ? '纯音频播放' : info.title,
  );
  final escapedWatermark = const HtmlEscape().convert(watermark);

  return '''
<!DOCTYPE html>
<html lang="zh-CN">
<head>
<meta charset="utf-8" />
<meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no" />
<link href="https://web.sdk.qcloud.com/player/tcplayer/release/v5.1.0/tcplayer.min.css" rel="stylesheet"/>
<style>
  * { box-sizing: border-box; }
  html, body {
    margin: 0;
    padding: 0;
    width: 100%;
    height: 100%;
    background: #0B1110;
    overflow: hidden;
    user-select: none;
    font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", "Microsoft YaHei", sans-serif;
  }
  #stage {
    position: relative;
    width: 100%;
    height: 100%;
    background: #0B1110;
  }
  #player-container,
  #direct-video,
  .tcplayer {
    width: 100% !important;
    height: 100% !important;
    background: #0B1110;
  }
  #direct-video {
    object-fit: contain;
    outline: none;
  }
  .qm-wm {
    position: fixed;
    right: 16px;
    top: 14px;
    color: rgba(255, 255, 255, 0.32);
    font: 12px sans-serif;
    pointer-events: none;
    z-index: 90;
  }
  #audio-cover {
    position: absolute;
    inset: 0 0 54px 0;
    display: none;
    flex-direction: column;
    align-items: center;
    justify-content: center;
    gap: 12px;
    background: radial-gradient(circle at center, rgba(0, 106, 96, 0.28) 0%, #0B1110 72%);
    color: #EAF4F2;
    pointer-events: none;
    z-index: 40;
    padding: 16px;
    text-align: center;
  }
  #audio-cover.visible {
    display: flex;
  }
  .qm-audio-icon {
    width: 68px;
    height: 68px;
    border-radius: 50%;
    background: rgba(127, 213, 199, 0.16);
    border: 1px solid rgba(127, 213, 199, 0.35);
    display: flex;
    align-items: center;
    justify-content: center;
    font-size: 28px;
  }
  .qm-audio-title {
    font-size: 14px;
    font-weight: 600;
    max-width: 82%;
    line-height: 1.4;
  }
  .qm-audio-sub {
    font-size: 12px;
    color: rgba(234, 244, 242, 0.68);
  }
</style>
</head>
<body>
  <div id="stage">
    <div id="player-mount" style="width:100%;height:100%;"></div>
    <div id="audio-cover" class="${audioOnly ? 'visible' : ''}">
      <div class="qm-audio-icon">&#127911;</div>
      <div class="qm-audio-title">$escapedTitle</div>
      <div class="qm-audio-sub">纯音频模式 · 可在下方进度条拖动或调倍速</div>
    </div>
  </div>
  ${showSelfWatermark ? '<div class="qm-wm">$escapedWatermark</div>' : ''}
  <script>
    (function () {
      var CFG = $cfgJson;
      var currentAudioOnly = !!CFG.audioOnly;
      var currentRate = 1.0;
      var lastSentSec = -1;
      var tcPlayer = null;
      var directVideo = null;
      var hlsInstance = null;

      function postToNative(payload) {
        try {
          if (window.flutter_inappwebview && typeof window.flutter_inappwebview.callHandler === 'function') {
            window.flutter_inappwebview.callHandler('QingMeiPlayer', payload);
          }
        } catch (e) {}
      }

      function setAudioCover(visible) {
        var el = document.getElementById('audio-cover');
        if (!el) return;
        if (visible) el.classList.add('visible');
        else el.classList.remove('visible');
      }

      function loadScript(src, onOk, onErr) {
        var s = document.createElement('script');
        s.src = src;
        s.async = true;
        s.onload = onOk;
        s.onerror = onErr;
        document.head.appendChild(s);
      }

      function cleanupPlayer() {
        if (tcPlayer) {
          try { tcPlayer.dispose(); } catch (e) {}
          tcPlayer = null;
        }
        if (hlsInstance) {
          try { hlsInstance.destroy(); } catch (e) {}
          hlsInstance = null;
        }
        if (directVideo) {
          try {
            directVideo.pause();
            directVideo.removeAttribute('src');
            directVideo.load();
          } catch (e) {}
          directVideo = null;
        }
        var mount = document.getElementById('player-mount');
        if (mount) mount.innerHTML = '';
        lastSentSec = -1;
      }

      function getCurrentTime() {
        try {
          if (tcPlayer && typeof tcPlayer.currentTime === 'function') {
            return Number(tcPlayer.currentTime()) || 0;
          }
          if (directVideo) return Number(directVideo.currentTime) || 0;
        } catch (e) {}
        return 0;
      }

      function getDuration() {
        try {
          if (tcPlayer && typeof tcPlayer.duration === 'function') {
            return Number(tcPlayer.duration()) || 0;
          }
          if (directVideo) return Number(directVideo.duration) || 0;
        } catch (e) {}
        return 0;
      }

      function seekTo(seconds) {
        var dur = getDuration();
        var target = Math.max(0, Number(seconds) || 0);
        if (dur > 0) target = Math.min(target, dur);
        try {
          if (tcPlayer && typeof tcPlayer.currentTime === 'function') {
            tcPlayer.currentTime(target);
          } else if (directVideo) {
            directVideo.currentTime = target;
          }
        } catch (e) {}
      }

      function togglePlay() {
        try {
          if (tcPlayer) {
            if (tcPlayer.paused()) tcPlayer.play();
            else tcPlayer.pause();
          } else if (directVideo) {
            if (directVideo.paused) directVideo.play();
            else directVideo.pause();
          }
        } catch (e) {}
      }

      function toggleMute() {
        try {
          if (tcPlayer && typeof tcPlayer.muted === 'function') {
            tcPlayer.muted(!tcPlayer.muted());
          } else if (directVideo) {
            directVideo.muted = !directVideo.muted;
          }
        } catch (e) {}
      }

      function toggleFullscreen() {
        try {
          if (tcPlayer && typeof tcPlayer.isFullscreen === 'function') {
            if (tcPlayer.isFullscreen()) tcPlayer.exitFullscreen();
            else tcPlayer.requestFullscreen();
            return;
          }
          var doc = document;
          var fsEl = doc.fullscreenElement || doc.webkitFullscreenElement;
          if (fsEl) {
            if (doc.exitFullscreen) doc.exitFullscreen();
            else if (doc.webkitExitFullscreen) doc.webkitExitFullscreen();
          } else {
            var target = directVideo || document.documentElement;
            if (target.requestFullscreen) target.requestFullscreen();
            else if (target.webkitRequestFullscreen) target.webkitRequestFullscreen();
            else if (directVideo && directVideo.webkitEnterFullscreen) directVideo.webkitEnterFullscreen();
          }
        } catch (e) {}
      }

      function initTcPlayer(resumeSec) {
        if (typeof window.TCPlayer !== 'function') {
          postToNative({ type: 'error', message: '官方腾讯云 TCPlayer SDK 未就绪' });
          return;
        }
        cleanupPlayer();
        setAudioCover(currentAudioOnly);

        var mount = document.getElementById('player-mount');
        var videoEl = document.createElement('video');
        videoEl.id = 'player-container';
        videoEl.setAttribute('preload', 'auto');
        videoEl.setAttribute('playsinline', '');
        videoEl.setAttribute('webkit-playsinline', '');
        mount.appendChild(videoEl);

        var tc = CFG.tc || {};
        var chosenPsign = (currentAudioOnly && tc.audioPsign) ? tc.audioPsign : (tc.videoPsign || '');
        var opts = {
          appID: tc.appID,
          fileID: tc.fileID,
          licenseUrl: tc.licenseUrl,
          autoplay: true,
          playbackRates: CFG.speeds || [0.75, 1.0, 1.25, 1.5, 2.0],
          webrtcConfig: {
            showLog: false,
            connectRetryCount: 3,
            connectRetryDelay: 1,
            receiveVideo: !currentAudioOnly
          }
        };
        if (tc.t) opts.t = tc.t;
        if (tc.us) opts.us = tc.us;
        if (chosenPsign) opts.psign = chosenPsign;
        else if (tc.sign) opts.sign = tc.sign;
        if (resumeSec > 0) opts.startTime = Math.floor(resumeSec);
        if (tc.showThirdWatermark && tc.watermark) {
          opts.plugins = {
            DynamicWatermark: {
              type: 'text',
              color: 'rgba(255,255,255,0.28)',
              content: tc.watermark,
              speed: 0.15,
              opacity: 1,
              fontSize: '14px'
            }
          };
        }

        try {
          var player = window.TCPlayer('player-container', opts);
          tcPlayer = player;
          postToNative({ type: 'ready' });
          if (player && typeof player.on === 'function') {
            player.on('loadedmetadata', function () {
              var d = Math.floor(getDuration());
              postToNative({ type: 'duration', duration: d });
              if (resumeSec > 0) {
                try { player.currentTime(resumeSec); } catch (e) {}
              }
              if (currentRate && currentRate !== 1.0) {
                try { player.playbackRate(currentRate); } catch (e) {}
              }
            });
            player.on('timeupdate', function () {
              var t = Math.floor(getCurrentTime());
              var d = Math.floor(getDuration());
              if (t !== lastSentSec) {
                lastSentSec = t;
                postToNative({ type: 'timeupdate', position: t, duration: d });
              }
            });
            player.on('ratechange', function () {
              try {
                var r = Number(player.playbackRate && player.playbackRate()) || 1.0;
                currentRate = r;
                postToNative({ type: 'ratechange', rate: r });
              } catch (e) {}
            });
            player.on('play', function () { postToNative({ type: 'playing', playing: true }); });
            player.on('pause', function () { postToNative({ type: 'playing', playing: false }); });
            player.on('ended', function () {
              postToNative({
                type: 'ended',
                position: Math.floor(getCurrentTime()),
                duration: Math.floor(getDuration())
              });
            });
            player.on('error', function (err) {
              var msg = (err && err.data && (err.data.message || err.data.code)) || (err && err.message) || '视频加载异常';
              postToNative({ type: 'error', message: String(msg) });
            });
          }
        } catch (e) {
          postToNative({ type: 'error', message: String(e) });
        }
      }

      function attachDirectStream(video, url, resumeSec) {
        var isHls = /\\.m3u8(\\?|#|\$)/i.test(url);
        var startPlayback = function () {
          if (resumeSec > 0) {
            try { video.currentTime = resumeSec; } catch (e) {}
          }
          if (currentRate && currentRate !== 1.0) {
            try { video.playbackRate = currentRate; } catch (e) {}
          }
          var p = video.play();
          if (p && typeof p.catch === 'function') p.catch(function () {});
        };

        if (isHls && !video.canPlayType('application/vnd.apple.mpegurl')) {
          var initHls = function () {
            if (window.Hls && window.Hls.isSupported()) {
              hlsInstance = new window.Hls();
              hlsInstance.loadSource(url);
              hlsInstance.attachMedia(video);
              hlsInstance.on(window.Hls.Events.MANIFEST_PARSED, startPlayback);
              hlsInstance.on(window.Hls.Events.ERROR, function (_, data) {
                if (data && data.fatal) {
                  postToNative({ type: 'error', message: 'HLS 视频流加载失败' });
                }
              });
            } else {
              video.src = url;
              startPlayback();
            }
          };
          if (window.Hls) initHls();
          else {
            loadScript(
              'https://cdn.jsdelivr.net/npm/hls.js@1/dist/hls.min.js',
              initHls,
              function () {
                video.src = url;
                startPlayback();
              }
            );
          }
        } else {
          video.src = url;
          startPlayback();
        }
      }

      function initDirectPlayer(resumeSec) {
        cleanupPlayer();
        setAudioCover(currentAudioOnly);

        var url = (currentAudioOnly && CFG.audioUrl)
            ? CFG.audioUrl
            : (CFG.playUrl || CFG.audioUrl || '');
        if (!url) {
          postToNative({ type: 'error', message: '暂无可播放的音视频地址' });
          return;
        }

        var mount = document.getElementById('player-mount');
        var video = document.createElement('video');
        video.id = 'direct-video';
        video.controls = true;
        video.autoplay = true;
        video.preload = 'auto';
        video.setAttribute('playsinline', '');
        video.setAttribute('webkit-playsinline', '');
        video.setAttribute('controlsList', 'nodownload');
        mount.appendChild(video);
        directVideo = video;

        video.addEventListener('loadedmetadata', function () {
          var d = Math.floor(getDuration());
          postToNative({ type: 'duration', duration: d });
          if (resumeSec > 0) {
            try { video.currentTime = resumeSec; } catch (e) {}
          }
        });
        video.addEventListener('timeupdate', function () {
          var t = Math.floor(getCurrentTime());
          var d = Math.floor(getDuration());
          if (t !== lastSentSec) {
            lastSentSec = t;
            postToNative({ type: 'timeupdate', position: t, duration: d });
          }
        });
        video.addEventListener('ratechange', function () {
          currentRate = Number(video.playbackRate) || 1.0;
          postToNative({ type: 'ratechange', rate: currentRate });
        });
        video.addEventListener('play', function () { postToNative({ type: 'playing', playing: true }); });
        video.addEventListener('pause', function () { postToNative({ type: 'playing', playing: false }); });
        video.addEventListener('ended', function () {
          postToNative({
            type: 'ended',
            position: Math.floor(getCurrentTime()),
            duration: Math.floor(getDuration())
          });
        });
        video.addEventListener('error', function () {
          postToNative({ type: 'error', message: '音视频加载失败，请检查网络后重试' });
        });

        attachDirectStream(video, url, resumeSec);
        postToNative({ type: 'ready' });
      }

      function bootstrap() {
        var startSec = Number(CFG.startTime) || 0;
        if (CFG.mode === 'direct') {
          initDirectPlayer(startSec);
        } else {
          loadScript(
            'https://osscdn2.zhongheschool.com/common/defaultType/202410/202410302021260428.js',
            function () { initTcPlayer(startSec); },
            function () {
              loadScript(
                'https://web.sdk.qcloud.com/player/tcplayer/release/v5.1.0/tcplayer.v5.1.0.min.js',
                function () { initTcPlayer(startSec); },
                function () { postToNative({ type: 'error', message: '无法加载官方 TCPlayer 播放脚本，请检查网络' }); }
              );
            }
          );
        }
      }

      document.addEventListener('keydown', function (e) {
        var tag = (e.target && e.target.tagName) ? e.target.tagName.toUpperCase() : '';
        if (tag === 'INPUT' || tag === 'TEXTAREA') return;
        if (e.code === 'Space') {
          e.preventDefault();
          togglePlay();
        } else if (e.code === 'ArrowLeft') {
          e.preventDefault();
          seekTo(getCurrentTime() - 15);
        } else if (e.code === 'ArrowRight') {
          e.preventDefault();
          seekTo(getCurrentTime() + 15);
        } else if (e.code === 'KeyF') {
          e.preventDefault();
          toggleFullscreen();
        } else if (e.code === 'KeyM') {
          e.preventDefault();
          toggleMute();
        }
      });

      window.__qmSeek = seekTo;
      window.__qmSeekBy = function (delta) { seekTo(getCurrentTime() + (Number(delta) || 0)); };
      window.__qmSetRate = function (rate) {
        var r = Number(rate);
        if (!isFinite(r) || r <= 0) return;
        currentRate = r;
        try {
          if (tcPlayer && typeof tcPlayer.playbackRate === 'function') {
            tcPlayer.playbackRate(r);
          } else if (directVideo) {
            directVideo.playbackRate = r;
          }
          postToNative({ type: 'ratechange', rate: r });
        } catch (e) {}
      };
      window.__qmPause = function () {
        try {
          if (tcPlayer) tcPlayer.pause();
          else if (directVideo) directVideo.pause();
        } catch (e) {}
      };
      window.__qmToggleFullscreen = toggleFullscreen;
      window.__qmSwitchAudioMode = function (nextAudioOnly, resumeSec) {
        var targetSec = (typeof resumeSec === 'number' && resumeSec >= 0)
            ? resumeSec
            : Math.floor(getCurrentTime());
        currentAudioOnly = !!nextAudioOnly;
        if (CFG.mode === 'direct') {
          initDirectPlayer(targetSec);
        } else {
          initTcPlayer(targetSec);
        }
      };

      bootstrap();
    })();
  </script>
</body>
</html>
''';
}

typedef LessonHeartbeatCallback = LessonPlaybackHeartbeatCallback;

/// Unified compliant lesson & teacher-video player built on `flutter_inappwebview`:
/// - Hosts official TCPlayer v5.1.0 for encrypted Tencent Cloud VOD (zero DRM bypass) and
///   HTML5 `<video>` + `hls.js` for direct streams inside a single Windows/Android WebView container.
/// - Keeps a single clean control bar inside the player viewport, and renders a lightweight
///   study-focused native toolbar outside (seek ±15s, timestamp, insert-to-note, audio-only, fullscreen).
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

  /// When `true` (e.g. inside the teacher-video explanation modal), hides the outer study toolbar
  /// and does not toggle the app-shell fullscreen provider.
  final bool compact;

  @override
  ConsumerState<LessonPlayerWidget> createState() => _LessonPlayerWidgetState();
}

class _LessonPlayerWidgetState extends ConsumerState<LessonPlayerWidget> {
  static final Uri _webView2DownloadUri =
      Uri.parse('https://developer.microsoft.com/zh-cn/microsoft-edge/webview2/');

  bool _audioOnly = false;
  bool _isFullscreen = false;
  late final ValueNotifier<({int position, int duration})> _progressNotifier;
  late final LessonHeartbeatManager _heartbeatManager;
  PlayerFullscreenNotifier? _fullscreenNotifier;

  bool _preparing = true;
  bool _missingWebView2 = false;
  String? _playerError;

  WebViewEnvironment? _windowsEnv;
  LoopbackHtmlHost? _loopbackHost;
  String? _initialWindowsUrl;
  String? _initialAndroidHtml;
  InAppWebViewController? _webController;

  int get _positionSecs => _progressNotifier.value.position;
  int get _durationSecs => _progressNotifier.value.duration;

  void _setProgress({int? position, int? duration}) {
    final cur = _progressNotifier.value;
    final nextPos = position ?? cur.position;
    final nextDur = (duration != null && duration > 0) ? duration : cur.duration;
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
    widget.controller?.currentPositionSecs = widget.playInfo.lastPlayPosition;
    widget.controller?.attach(onSeek: _seekTo, onPause: _pause);
    _prepareInitialLoad();
  }

  @override
  void didUpdateWidget(covariant LessonPlayerWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    _heartbeatManager.onHeartbeat = widget.onHeartbeat;
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller?.detach(onSeek: _seekTo, onPause: _pause);
      widget.controller?.attach(onSeek: _seekTo, onPause: _pause);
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
      _playerError = null;
      _setWakelock(false);
      _reloadCurrentPlayInfo();
    }
  }

  @override
  void dispose() {
    _heartbeatManager.dispose();
    widget.controller?.detach(onSeek: _seekTo, onPause: _pause);
    _setWakelock(false);
    if (_isFullscreen) {
      _restoreSystemAfterFullscreen(fromDispose: true);
    }
    unawaited(_loopbackHost?.close());
    _loopbackHost = null;
    _webController = null;
    _progressNotifier.dispose();
    super.dispose();
  }

  Future<void> _setWakelock(bool enabled) async {
    if (QingMeiWebViewEnv.isTestEnv || !QingMeiWebViewEnv.isSupportedPlatform) {
      return;
    }
    try {
      if (enabled) {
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
      if (mounted) {
        setState(() => _preparing = false);
      }
      return;
    }

    final html = buildLessonPlayerHtml(
      widget.playInfo,
      audioOnly: _audioOnly,
      startPositionSecs: _positionSecs,
    );

    try {
      if (QingMeiWebViewEnv.isWindows) {
        final env = await QingMeiWebViewEnv.ensureWindowsEnvironment();
        if (!mounted) return;
        if (env == null) {
          setState(() {
            _preparing = false;
            _missingWebView2 = true;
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
          if (_playerError != null) {
            setState(() => _playerError = null);
          }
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
      if (!widget.compact) {
        _fullscreenNotifier?.setFullscreen(true);
      }
      try {
        WindowManager.instance.getCurrent()?.isFullScreen = true;
      } catch (_) {}
    }
    if (mounted) setState(() {});
  }

  void _onExitFullscreen() {
    if (!_isFullscreen) return;
    _restoreSystemAfterFullscreen(fromDispose: false);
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
          // Defer provider mutation out of dispose lifecycle using cached notifier.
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

  Future<void> _seekTo(int seconds) async {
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

  Future<void> _pause() async {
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

  Future<void> _toggleFullscreen() async {
    if (_webController != null) {
      try {
        await _webController!.evaluateJavascript(
          source: 'window.__qmToggleFullscreen && window.__qmToggleFullscreen();',
        );
      } catch (_) {}
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ext = context.qmColors;
    final info = widget.playInfo;
    final desktopFullscreen =
        !widget.compact && QingMeiWebViewEnv.isWindows && _isFullscreen;

    final videoStage = Container(
      color: const Color(0xFF0B1110),
      child: _buildVideoFrame(info, cs),
    );

    if (desktopFullscreen) {
      return SizedBox.expand(child: videoStage);
    }

    final supportsAudioToggle = info.supportsAudioOnly ||
        (info.audioUrl?.isNotEmpty ?? false) ||
        (info.audioPsign?.isNotEmpty ?? false);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(widget.compact ? 14 : 20),
          child: AspectRatio(
            aspectRatio: 16 / 9,
            child: videoStage,
          ),
        ),
        if (!widget.compact) ...[
          const SizedBox(height: 10),
          // Lightweight study-focused native toolbar (main playback controls live inside player)
          Container(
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
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton.filledTonal(
                      tooltip: '后退 15 秒',
                      visualDensity: VisualDensity.compact,
                      onPressed: () => _seekTo(_positionSecs - 15),
                      icon: const Icon(Icons.fast_rewind_rounded, size: 19),
                    ),
                    const SizedBox(width: 6),
                    IconButton.filledTonal(
                      tooltip: '快进 15 秒',
                      visualDensity: VisualDensity.compact,
                      onPressed: () => _seekTo(_positionSecs + 15),
                      icon: const Icon(Icons.fast_forward_rounded, size: 19),
                    ),
                    const SizedBox(width: 10),
                    ValueListenableBuilder<({int position, int duration})>(
                      valueListenable: _progressNotifier,
                      builder: (context, progress, _) => Text(
                        '${formatDurationSecs(progress.position)} / ${formatDurationSecs(progress.duration)}',
                        style: Theme.of(context).textTheme.labelMedium?.copyWith(
                              fontFeatures: const [FontFeature.tabularFigures()],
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
                  children: [
                    if (widget.onInsertTimestamp != null)
                      ActionChip(
                        avatar: const Icon(Icons.more_time_rounded, size: 16),
                        label: const Text('记时间戳'),
                        tooltip: '将当前播放时间插入笔记',
                        visualDensity: VisualDensity.compact,
                        onPressed: widget.onInsertTimestamp,
                      ),
                    if (supportsAudioToggle)
                      FilterChip(
                        selected: _audioOnly,
                        avatar: Icon(
                          _audioOnly ? Icons.headphones_rounded : Icons.videocam_rounded,
                          size: 16,
                        ),
                        label: Text(_audioOnly ? '纯音频中' : '纯音频'),
                        onSelected: (_) => _toggleAudioOnly(),
                        visualDensity: VisualDensity.compact,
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
          ),
        ],
      ],
    );
  }

  Widget _buildVideoFrame(LessonPlayInfo info, ColorScheme cs) {
    if (_missingWebView2) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.web_asset_off_rounded, size: 42, color: cs.primary),
              const SizedBox(height: 10),
              const Text(
                '当前 Windows 系统缺少 Microsoft Edge WebView2 运行时',
                style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 6),
              const Text(
                '安装 WebView2 后重启青梅即可正常播放课程视频',
                style: TextStyle(color: Colors.white60, fontSize: 12),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 12),
              FilledButton.tonalIcon(
                onPressed: () => launchUrl(
                  _webView2DownloadUri,
                  mode: LaunchMode.externalApplication,
                ),
                icon: const Icon(Icons.download_rounded, size: 16),
                label: const Text('下载 WebView2 运行时'),
              ),
            ],
          ),
        ),
      );
    }

    if (_playerError != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline_rounded, size: 36, color: Colors.white70),
              const SizedBox(height: 10),
              Text(
                _playerError!,
                style: const TextStyle(color: Colors.white70),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 12),
              FilledButton.tonalIcon(
                onPressed: () {
                  setState(() => _playerError = null);
                  _reloadCurrentPlayInfo();
                },
                icon: const Icon(Icons.refresh_rounded, size: 16),
                label: const Text('重试加载'),
              ),
            ],
          ),
        ),
      );
    }

    if (!_preparing &&
        !QingMeiWebViewEnv.isTestEnv &&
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
          iframeAllowFullscreen: true,
          transparentBackground: false,
          useHybridComposition: true,
          disableContextMenu: true,
          supportZoom: false,
          useShouldOverrideUrlLoading: true,
        ),
        shouldOverrideUrlLoading: (_, navigationAction) async {
          return QingMeiWebViewEnv.playerNavigationPolicy(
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
            handlerName: 'QingMeiPlayer',
            callback: (args) {
              if (args.isNotEmpty) {
                _handlePlayerMessage(args.first);
              }
              return null;
            },
          );
        },
        onEnterFullscreen: (_) => _onEnterFullscreen(),
        onExitFullscreen: (_) => _onExitFullscreen(),
        onReceivedError: (_, request, error) {
          if (request.isForMainFrame == true && mounted) {
            setState(() => _playerError = '播放器页面加载失败：${error.description}');
          }
        },
      );
    }

    final isUnsupported =
        !QingMeiWebViewEnv.isTestEnv && !QingMeiWebViewEnv.isSupportedPlatform;

    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            _audioOnly
                ? Icons.headphones_rounded
                : (info.isEncryptedTencentVod
                    ? Icons.smart_display_rounded
                    : Icons.ondemand_video_rounded),
            size: 46,
            color: cs.primary,
          ),
          const SizedBox(height: 10),
          Text(
            info.title.isEmpty ? '准备播放' : info.title,
            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 4),
          Text(
            isUnsupported
                ? '当前平台暂不支持内嵌视频播放'
                : (_audioOnly ? '纯音频模式已就绪' : '正在加载视频...'),
            style: const TextStyle(color: Colors.white60, fontSize: 12),
          ),
        ],
      ),
    );
  }
}
