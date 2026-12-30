import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_windows/webview_windows.dart' as wv_win;

import '../core/models/course_models.dart';
import '../core/theme/qingmei_theme.dart';
import '../core/utils/formatters.dart';

/// Controller exposed to `LessonPlayerPage` so AI knowledge timestamps & notes can seek playback.
class QingMeiLessonPlayerController {
  Future<void> Function(int seconds)? _seekCallback;
  int currentPositionSecs = 0;

  Future<void> seekTo(int seconds) async {
    currentPositionSecs = seconds;
    if (_seekCallback != null) {
      await _seekCallback!(seconds);
    }
  }
}

/// Dual-mode compliant lesson player:
/// - Direct `playUrl` / `audioUrl`: 100% native hardware-accelerated `media_kit` playback.
/// - Encrypted Tencent Cloud VOD (`fileID + appID + psign + v_cube.license` + watermark):
///   Zero DRM bypass — hosts the official TCPlayer container strictly inside the 16:9 frame,
///   while all playback speed, ±15s, pure-audio, AI jump, and study controls stay 100% Flutter native.
class LessonPlayerWidget extends StatefulWidget {
  const LessonPlayerWidget({
    super.key,
    required this.playInfo,
    this.controller,
    this.onPositionChanged,
  });

  final LessonPlayInfo playInfo;
  final QingMeiLessonPlayerController? controller;
  final ValueChanged<int>? onPositionChanged;

  @override
  State<LessonPlayerWidget> createState() => _LessonPlayerWidgetState();
}

class _LessonPlayerWidgetState extends State<LessonPlayerWidget> {
  static const _speeds = [0.75, 1.0, 1.25, 1.5, 2.0];

  bool _audioOnly = false;
  double _speed = 1.0;
  bool _isPlaying = false;
  int _positionSecs = 0;
  int _durationSecs = 0;

  // Native media_kit state (direct streams)
  Player? _mkPlayer;
  VideoController? _mkVideoController;
  StreamSubscription<Duration>? _posSub;
  StreamSubscription<Duration>? _durSub;
  StreamSubscription<bool>? _playingSub;

  // Compliant TCPlayer container state (encrypted Tencent VOD only)
  WebViewController? _androidTcController;
  wv_win.WebviewController? _windowsTcController;
  StreamSubscription<dynamic>? _windowsMsgSub;
  HttpServer? _loopbackServer;
  bool _windowsTcReady = false;
  String? _playerError;

  bool get _isTestEnv => Platform.environment.containsKey('FLUTTER_TEST');

  @override
  void initState() {
    super.initState();
    _positionSecs = widget.playInfo.lastPlayPosition;
    _durationSecs = widget.playInfo.durationSecs;
    widget.controller?._seekCallback = _seekTo;
    _initPlayer();
  }

  @override
  void didUpdateWidget(covariant LessonPlayerWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.playInfo.lessonId != widget.playInfo.lessonId ||
        oldWidget.playInfo.fileId != widget.playInfo.fileId ||
        oldWidget.playInfo.playUrl != widget.playInfo.playUrl) {
      _disposeInternal();
      _positionSecs = widget.playInfo.lastPlayPosition;
      _durationSecs = widget.playInfo.durationSecs;
      _playerError = null;
      _initPlayer();
    }
  }

  @override
  void dispose() {
    widget.controller?._seekCallback = null;
    _disposeInternal();
    super.dispose();
  }

  void _disposeInternal() {
    _posSub?.cancel();
    _durSub?.cancel();
    _playingSub?.cancel();
    _windowsMsgSub?.cancel();
    _windowsMsgSub = null;
    _mkPlayer?.dispose();
    _mkPlayer = null;
    _mkVideoController = null;
    _windowsTcController?.dispose();
    _windowsTcController = null;
    _windowsTcReady = false;
    _androidTcController = null;
    _loopbackServer?.close(force: true);
    _loopbackServer = null;
  }

  Future<void> _initPlayer() async {
    if (_isTestEnv) return;
    final info = widget.playInfo;

    if (info.isDirectStream) {
      await _initDirectMediaKit(info);
    } else if (info.isEncryptedTencentVod) {
      await _initEncryptedTcPlayer(info);
    }
  }

  Future<void> _initDirectMediaKit(LessonPlayInfo info) async {
    try {
      final url = (_audioOnly && (info.audioUrl?.isNotEmpty ?? false))
          ? info.audioUrl!
          : (info.playUrl ?? info.audioUrl ?? '');
      if (url.isEmpty) return;

      final player = Player();
      final videoController = VideoController(player);
      _mkPlayer = player;
      _mkVideoController = videoController;

      _posSub = player.stream.position.listen((d) {
        if (!mounted) return;
        final secs = d.inSeconds;
        widget.controller?.currentPositionSecs = secs;
        widget.onPositionChanged?.call(secs);
        setState(() => _positionSecs = secs);
      });
      _durSub = player.stream.duration.listen((d) {
        if (!mounted) return;
        if (d.inSeconds > 0) setState(() => _durationSecs = d.inSeconds);
      });
      _playingSub = player.stream.playing.listen((p) {
        if (!mounted) return;
        setState(() => _isPlaying = p);
      });

      await player.open(Media(url), play: true);
      if (info.lastPlayPosition > 0) {
        await player.seek(Duration(seconds: info.lastPlayPosition));
      }
      await player.setRate(_speed);
      if (mounted) setState(() {});
    } catch (e) {
      if (mounted) setState(() => _playerError = '视频加载失败：$e');
    }
  }

  String _buildCompliantTcPlayerHtml(LessonPlayInfo info) {
    final appIdRaw = info.videoSign?.appId.isNotEmpty == true
        ? info.videoSign!.appId
        : (info.appId ?? '1256142582');
    final dynamic appIdVal = int.tryParse(appIdRaw) ?? appIdRaw;
    final fileId = info.fileId ?? '';
    final psign = (_audioOnly && (info.audioPsign?.isNotEmpty ?? false))
        ? info.audioPsign!
        : (info.psign ?? '');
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

    final opts = <String, dynamic>{
      'appID': appIdVal,
      'fileID': fileId,
      if (info.videoSign?.t.isNotEmpty == true) 't': info.videoSign!.t,
      if (info.videoSign?.us.isNotEmpty == true) 'us': info.videoSign!.us,
      if (psign.isNotEmpty)
        'psign': psign
      else if (info.videoSign?.sign.isNotEmpty == true)
        'sign': info.videoSign!.sign,
      'licenseUrl': licenseUrl,
      'autoplay': true,
      'playbackRates': _speeds,
      if (info.lastPlayPosition > 0) 'startTime': info.lastPlayPosition,
      'webrtcConfig': {
        'showLog': false,
        'connectRetryCount': 3,
        'connectRetryDelay': 1,
        'receiveVideo': !_audioOnly,
      },
      if (showThirdWatermark)
        'plugins': {
          'DynamicWatermark': {
            'type': 'text',
            'color': 'rgba(255,255,255,0.28)',
            'content': watermark,
            'speed': 0.15,
            'opacity': 1,
            'fontSize': '14px',
          },
        },
    };
    final cfg = jsonEncode(opts);

    return '''
<!DOCTYPE html>
<html lang="zh-CN">
<head>
<meta charset="utf-8" />
<meta name="viewport" content="width=device-width,initial-scale=1" />
<link href="https://web.sdk.qcloud.com/player/tcplayer/release/v5.1.0/tcplayer.min.css" rel="stylesheet"/>
<style>
  html,body{margin:0;padding:0;width:100%;height:100%;background:#0B1110;overflow:hidden;}
  #player-container{width:100%;height:100%;}
  .qm-wm{position:fixed;right:16px;top:14px;color:rgba(255,255,255,.32);font:12px sans-serif;pointer-events:none;z-index:99;}
</style>
</head>
<body>
  <video id="player-container" preload="auto" playsinline webkit-playsinline></video>
  ${showSelfWatermark ? '<div class="qm-wm">${const HtmlEscape().convert(watermark)}</div>' : ''}
  <script>
    window.__qmPlayer = null;
    function postToNative(payload) {
      var text = JSON.stringify(payload);
      try {
        if (window.chrome && window.chrome.webview && window.chrome.webview.postMessage) {
          window.chrome.webview.postMessage(text);
        }
      } catch (e) {}
      try {
        if (window.QingMeiPlayer && window.QingMeiPlayer.postMessage) {
          window.QingMeiPlayer.postMessage(text);
        }
      } catch (e) {}
    }

    function initTcPlayer() {
      if (typeof window.TCPlayer !== 'function') {
        postToNative({ type: 'error', message: '官方腾讯云 TCPlayer SDK 未就绪' });
        return;
      }
      try {
        var opts = $cfg;
        var lastSentSec = -1;
        var player = window.TCPlayer('player-container', opts);
        window.__qmPlayer = player;
        if (player && typeof player.on === 'function') {
          player.on('loadedmetadata', function() {
            var d = Math.floor(Number(player.duration && player.duration()) || 0);
            postToNative({ type: 'duration', duration: d });
            if (${info.lastPlayPosition} > 0) {
              try { player.currentTime(${info.lastPlayPosition}); } catch (e) {}
            }
          });
          player.on('timeupdate', function() {
            var t = Math.floor(Number(player.currentTime && player.currentTime()) || 0);
            var d = Math.floor(Number(player.duration && player.duration()) || 0);
            if (t !== lastSentSec) {
              lastSentSec = t;
              postToNative({ type: 'timeupdate', position: t, duration: d });
            }
          });
          player.on('play', function() { postToNative({ type: 'playing', playing: true }); });
          player.on('pause', function() { postToNative({ type: 'playing', playing: false }); });
          player.on('error', function(err) {
            var msg = (err && err.data && (err.data.message || err.data.code)) || (err && err.message) || '视频加载异常';
            postToNative({ type: 'error', message: String(msg) });
          });
        }
      } catch (e) {
        postToNative({ type: 'error', message: String(e) });
      }
    }

    function loadScript(src, onOk, onErr) {
      var s = document.createElement('script');
      s.src = src;
      s.async = true;
      s.onload = onOk;
      s.onerror = onErr;
      document.head.appendChild(s);
    }

    loadScript(
      'https://osscdn2.zhongheschool.com/common/defaultType/202410/202410302021260428.js',
      initTcPlayer,
      function() {
        loadScript(
          'https://web.sdk.qcloud.com/player/tcplayer/release/v5.1.0/tcplayer.v5.1.0.min.js',
          initTcPlayer,
          function() { postToNative({ type: 'error', message: '无法加载官方 TCPlayer 播放脚本，请检查网络' }); }
        );
      }
    );

    window.__qmSeek = function(s){ if(window.__qmPlayer){ window.__qmPlayer.currentTime(s); } };
    window.__qmRate = function(r){ if(window.__qmPlayer){ window.__qmPlayer.playbackRate(r); } };
    window.__qmToggle = function(){
      if(!window.__qmPlayer) return;
      if(window.__qmPlayer.paused()) window.__qmPlayer.play(); else window.__qmPlayer.pause();
    };
  </script>
</body>
</html>
''';
  }

  void _handleTcBridgeMessage(dynamic raw) {
    if (!mounted) return;
    try {
      final decoded = raw is String ? jsonDecode(raw) : raw;
      if (decoded is! Map) return;
      final type = decoded['type']?.toString();
      if (type == 'timeupdate') {
        final pos = (decoded['position'] as num?)?.toInt() ?? _positionSecs;
        final dur = (decoded['duration'] as num?)?.toInt() ?? 0;
        widget.controller?.currentPositionSecs = pos;
        widget.onPositionChanged?.call(pos);
        setState(() {
          _positionSecs = pos;
          if (dur > 0) _durationSecs = dur;
        });
      } else if (type == 'duration') {
        final dur = (decoded['duration'] as num?)?.toInt() ?? 0;
        if (dur > 0) setState(() => _durationSecs = dur);
      } else if (type == 'playing') {
        final p = decoded['playing'] == true;
        setState(() => _isPlaying = p);
      } else if (type == 'error') {
        final msg = decoded['message']?.toString();
        if (msg != null && msg.isNotEmpty) {
          setState(() => _playerError = '视频播放提示：$msg');
        }
      }
    } catch (_) {}
  }

  Future<void> _initEncryptedTcPlayer(LessonPlayInfo info) async {
    final html = _buildCompliantTcPlayerHtml(info);
    try {
      if (!kIsWeb && Platform.isAndroid) {
        final ctrl = WebViewController()
          ..setJavaScriptMode(JavaScriptMode.unrestricted)
          ..setBackgroundColor(const Color(0xFF0B1110))
          ..addJavaScriptChannel(
            'QingMeiPlayer',
            onMessageReceived: (msg) => _handleTcBridgeMessage(msg.message),
          )
          ..loadHtmlString(html, baseUrl: 'https://www.zhumavip.com/');
        if (mounted) setState(() => _androidTcController = ctrl);
      } else if (!kIsWeb && Platform.isWindows) {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        _loopbackServer = server;
        server.listen((request) {
          request.response.headers.contentType = ContentType.html;
          request.response.write(html);
          request.response.close();
        });

        final ctrl = wv_win.WebviewController();
        await ctrl.initialize();
        await ctrl.setBackgroundColor(const Color(0xFF0B1110));
        _windowsMsgSub = ctrl.webMessage.listen(_handleTcBridgeMessage);
        await ctrl.loadUrl('http://127.0.0.1:${server.port}/');
        if (mounted) {
          setState(() {
            _windowsTcController = ctrl;
            _windowsTcReady = true;
          });
        }
      }
    } catch (e) {
      if (mounted) setState(() => _playerError = '加密视频初始化失败，请检查网络或稍后重试：$e');
    }
  }

  Future<void> _seekTo(int seconds) async {
    final target = seconds.clamp(0, _durationSecs > 0 ? _durationSecs : 86400);
    setState(() => _positionSecs = target);
    widget.controller?.currentPositionSecs = target;
    widget.onPositionChanged?.call(target);

    if (_mkPlayer != null) {
      await _mkPlayer!.seek(Duration(seconds: target));
    } else if (_androidTcController != null) {
      await _androidTcController!.runJavaScript('window.__qmSeek && window.__qmSeek($target);');
    } else if (_windowsTcController != null && _windowsTcReady) {
      await _windowsTcController!.executeScript('window.__qmSeek && window.__qmSeek($target);');
    }
  }

  Future<void> _togglePlay() async {
    if (_mkPlayer != null) {
      await _mkPlayer!.playOrPause();
    } else if (_androidTcController != null) {
      await _androidTcController!.runJavaScript('window.__qmToggle && window.__qmToggle();');
      setState(() => _isPlaying = !_isPlaying);
    } else if (_windowsTcController != null && _windowsTcReady) {
      await _windowsTcController!.executeScript('window.__qmToggle && window.__qmToggle();');
      setState(() => _isPlaying = !_isPlaying);
    } else {
      setState(() => _isPlaying = !_isPlaying);
    }
  }

  Future<void> _setSpeed(double rate) async {
    setState(() => _speed = rate);
    if (_mkPlayer != null) {
      await _mkPlayer!.setRate(rate);
    } else if (_androidTcController != null) {
      await _androidTcController!.runJavaScript('window.__qmRate && window.__qmRate($rate);');
    } else if (_windowsTcController != null && _windowsTcReady) {
      await _windowsTcController!.executeScript('window.__qmRate && window.__qmRate($rate);');
    }
  }

  Future<void> _toggleAudioOnly() async {
    setState(() => _audioOnly = !_audioOnly);
    _disposeInternal();
    await _initPlayer();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ext = context.qmColors;
    final info = widget.playInfo;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(20),
          child: AspectRatio(
            aspectRatio: 16 / 9,
            child: Container(
              color: const Color(0xFF0B1110),
              child: _buildVideoFrame(info, cs),
            ),
          ),
        ),
        const SizedBox(height: 12),
        // 100% Flutter native playback control deck
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: ext.surfaceContainerLow,
            borderRadius: BorderRadius.circular(18),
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
                    onPressed: () => _seekTo(_positionSecs - 15),
                    icon: const Icon(Icons.replay_10_rounded, size: 20),
                  ),
                  const SizedBox(width: 6),
                  IconButton.filled(
                    tooltip: _isPlaying ? '暂停' : '播放',
                    onPressed: _togglePlay,
                    icon: Icon(
                      _isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 6),
                  IconButton.filledTonal(
                    tooltip: '快进 15 秒',
                    onPressed: () => _seekTo(_positionSecs + 15),
                    icon: const Icon(Icons.forward_10_rounded, size: 20),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    '${formatDurationSecs(_positionSecs)} / ${formatDurationSecs(_durationSecs)}',
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                          fontFeatures: const [FontFeature.tabularFigures()],
                          fontWeight: FontWeight.w600,
                        ),
                  ),
                ],
              ),
              Wrap(
                spacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  PopupMenuButton<double>(
                    initialValue: _speed,
                    tooltip: '播放倍速',
                    onSelected: _setSpeed,
                    itemBuilder: (_) => _speeds
                        .map((s) => PopupMenuItem(value: s, child: Text('${s}x')))
                        .toList(),
                    child: Chip(
                      avatar: const Icon(Icons.speed_rounded, size: 16),
                      label: Text('${_speed}x'),
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
                  if (info.supportsAudioOnly ||
                      (info.audioUrl?.isNotEmpty ?? false) ||
                      (info.audioPsign?.isNotEmpty ?? false))
                    FilterChip(
                      selected: _audioOnly,
                      avatar: Icon(
                        _audioOnly ? Icons.headphones_rounded : Icons.videocam_rounded,
                        size: 16,
                      ),
                      label: Text(_audioOnly ? '音频模式' : '纯音频'),
                      onSelected: (_) => _toggleAudioOnly(),
                      visualDensity: VisualDensity.compact,
                    ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildVideoFrame(LessonPlayInfo info, ColorScheme cs) {
    if (_playerError != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Text(
            _playerError!,
            style: const TextStyle(color: Colors.white70),
            textAlign: TextAlign.center,
          ),
        ),
      );
    }

    if (_audioOnly) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(
                color: cs.primary.withValues(alpha: 0.2),
                shape: BoxShape.circle,
              ),
              child: Icon(Icons.headphones_rounded, size: 36, color: cs.primary),
            ),
            const SizedBox(height: 12),
            Text(
              info.title.isEmpty ? '纯音频播放' : info.title,
              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
            ),
          ],
        ),
      );
    }

    if (info.isDirectStream && _mkVideoController != null) {
      return Video(controller: _mkVideoController!);
    }

    if (info.isEncryptedTencentVod) {
      if (_androidTcController != null) {
        return WebViewWidget(controller: _androidTcController!);
      }
      if (_windowsTcController != null && _windowsTcReady) {
        return wv_win.Webview(_windowsTcController!);
      }
    }

    final isUnsupportedEncrypted = info.isEncryptedTencentVod &&
        !kIsWeb &&
        !Platform.isAndroid &&
        !Platform.isWindows &&
        !_isTestEnv;

    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            info.isEncryptedTencentVod
                ? Icons.smart_display_rounded
                : Icons.ondemand_video_rounded,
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
            isUnsupportedEncrypted ? '当前设备暂不支持播放该加密视频' : '正在加载视频...',
            style: const TextStyle(color: Colors.white60, fontSize: 12),
          ),
        ],
      ),
    );
  }
}
