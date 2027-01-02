import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import '../models/course_models.dart';
import 'player_models.dart';

/// HTTP response envelope used by [TencentVodResolver] so unit tests can inject
/// fast, deterministic mock responses without touching real sockets.
class VodHttpResponse {
  const VodHttpResponse({
    required this.statusCode,
    required this.body,
    this.headers = const <String, String>{},
  });

  final int statusCode;
  final String body;
  final Map<String, String> headers;
}

/// Injectable HTTP GET fetcher signature for [TencentVodResolver].
typedef VodHttpFetcher = Future<VodHttpResponse> Function(
  Uri uri, {
  required Map<String, String> headers,
  Duration timeout,
});

/// User-facing exception thrown when a [LessonPlayInfo] cannot be resolved into
/// a playable stream.
class TencentVodResolveException implements Exception {
  const TencentVodResolveException(this.message, {this.code});

  final String message;
  final int? code;

  @override
  String toString() => message;
}

/// Resolves [LessonPlayInfo] into direct or official Tencent Cloud VOD
/// (`playvideo.qcloud.com/getplayinfo/v4/{appId}/{fileId}`) streams for
/// `media_kit` / `libmpv` playback.
class TencentVodResolver {
  TencentVodResolver({
    VodHttpFetcher? httpFetcher,
    this.timeout = const Duration(seconds: 12),
    this.referer = defaultReferer,
    this.userAgent = defaultUserAgent,
  }) : _httpFetcher = httpFetcher ?? _defaultHttpFetcher;

  static const String defaultAppId = '1256142582';
  static const String defaultReferer = 'https://www.zhumavip.com/';
  static const String defaultOrigin = 'https://www.zhumavip.com';
  static const String defaultUserAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';

  static const Map<String, String> defaultStreamHeaders = <String, String>{
    'Referer': defaultReferer,
    'Origin': defaultOrigin,
    'User-Agent': defaultUserAgent,
  };

  final VodHttpFetcher _httpFetcher;
  final Duration timeout;
  final String referer;
  final String userAgent;

  Map<String, String> get streamHeaders => <String, String>{
        'Referer': referer,
        'Origin': defaultOrigin,
        'User-Agent': userAgent,
      };

  /// Synthesizes an offline, deterministic [ResolvedLessonMedia] for headless
  /// `FLUTTER_TEST` widget runs when no mock [TencentVodResolver] was injected.
  static ResolvedLessonMedia headlessFallback(LessonPlayInfo info) {
    final directPlay = info.playUrl?.trim() ?? '';
    final directAudio = info.audioUrl?.trim() ?? '';
    final fileId = info.fileId?.trim() ?? '';
    final primaryUrl = directPlay.isNotEmpty
        ? directPlay
        : (directAudio.isNotEmpty
            ? directAudio
            : 'https://vod.headless.test/$fileId/master.m3u8');
    final isAudioSource = directPlay.isEmpty && directAudio.isNotEmpty;
    final autoQuality = LessonStreamQuality(
      id: isAudioSource ? 'audio' : 'auto',
      label: isAudioSource ? '纯音频' : '自动',
      url: primaryUrl,
      isAuto: true,
    );
    final resolvedAudio = directAudio.isNotEmpty
        ? directAudio
        : ((info.audioPsign?.trim().isNotEmpty ?? false)
            ? 'https://vod.headless.test/$fileId/audio.m3u8'
            : null);

    return ResolvedLessonMedia(
      qualities: <LessonStreamQuality>[autoQuality],
      defaultQuality: autoQuality,
      audioStreamUrl: resolvedAudio,
      httpHeaders: defaultStreamHeaders,
      durationSecs: info.durationSecs > 0 ? info.durationSecs : null,
      isAudioOnlySource: isAudioSource,
    );
  }

  /// Resolves [info] into sorted quality streams, audio stream URL, and HTTP
  /// headers required by `libmpv`.
  Future<ResolvedLessonMedia> resolve(LessonPlayInfo info) async {
    if (!info.isPlayable) {
      throw const TencentVodResolveException('暂无可播放的视频源');
    }

    final headers = streamHeaders;
    final directPlayUrl = info.playUrl?.trim() ?? '';
    final directAudioUrl = info.audioUrl?.trim() ?? '';

    if (info.isDirectStream) {
      if (directPlayUrl.isNotEmpty) {
        final quality = LessonStreamQuality(
          id: 'direct',
          label: '自动',
          url: directPlayUrl,
          isAuto: true,
        );
        return ResolvedLessonMedia(
          qualities: <LessonStreamQuality>[quality],
          defaultQuality: quality,
          audioStreamUrl: directAudioUrl.isNotEmpty ? directAudioUrl : null,
          httpHeaders: headers,
          durationSecs: info.durationSecs > 0 ? info.durationSecs : null,
        );
      }

      // Pure audio direct stream (only audioUrl provided).
      final audioQuality = LessonStreamQuality(
        id: 'direct-audio',
        label: '纯音频',
        url: directAudioUrl,
        isAuto: true,
      );
      return ResolvedLessonMedia(
        qualities: <LessonStreamQuality>[audioQuality],
        defaultQuality: audioQuality,
        audioStreamUrl: directAudioUrl,
        httpHeaders: headers,
        durationSecs: info.durationSecs > 0 ? info.durationSecs : null,
        isAudioOnlySource: true,
      );
    }

    // Mode B: Official Tencent Cloud VOD PlayInfo v4 resolution.
    final fileId = info.fileId?.trim() ?? '';
    if (fileId.isEmpty) {
      throw const TencentVodResolveException('课程视频缺少有效的 fileId');
    }

    final appId = _resolveAppId(info);
    final videoPsign = info.psign?.trim() ?? '';
    final audioPsign = info.audioPsign?.trim() ?? '';
    final hasVideoSign = info.videoSign != null &&
        (info.videoSign!.t.trim().isNotEmpty ||
            info.videoSign!.us.trim().isNotEmpty ||
            info.videoSign!.sign.trim().isNotEmpty);

    // If only audioPsign is provided (no video psign and no videoSign), treat
    // the VOD asset as an audio-only lesson.
    if (videoPsign.isEmpty && !hasVideoSign && audioPsign.isNotEmpty) {
      final audioPayload = await _fetchPlayInfoPayload(
        appId: appId,
        fileId: fileId,
        psign: audioPsign,
      );
      final parsedAudio = _parsePlayInfoPayload(
        audioPayload,
        headers: headers,
        fallbackDurationSecs: info.durationSecs,
      );
      final bestAudioUrl =
          parsedAudio.audioStreamUrl ?? parsedAudio.defaultQuality.url;
      final audioQuality = LessonStreamQuality(
        id: 'vod-audio',
        label: '纯音频',
        url: bestAudioUrl,
        isAuto: true,
      );
      return ResolvedLessonMedia(
        qualities: <LessonStreamQuality>[audioQuality],
        defaultQuality: audioQuality,
        audioStreamUrl: bestAudioUrl,
        httpHeaders: headers,
        durationSecs: parsedAudio.durationSecs,
        isAudioOnlySource: true,
      );
    }

    // Fetch primary video PlayInfo, and concurrently resolve dedicated
    // audioPsign when present (non-fatal if audioPsign fails).
    final videoFuture = _fetchPlayInfoPayload(
      appId: appId,
      fileId: fileId,
      psign: videoPsign.isNotEmpty ? videoPsign : null,
      videoSign: videoPsign.isEmpty ? info.videoSign : null,
    );

    Future<String?>? dedicatedAudioFuture;
    if (directAudioUrl.isNotEmpty) {
      dedicatedAudioFuture = Future<String?>.value(directAudioUrl);
    } else if (audioPsign.isNotEmpty && audioPsign != videoPsign) {
      dedicatedAudioFuture = _resolveAudioPsignSafely(
        appId: appId,
        fileId: fileId,
        audioPsign: audioPsign,
      );
    }

    final videoPayload = await videoFuture;
    final parsed = _parsePlayInfoPayload(
      videoPayload,
      headers: headers,
      fallbackDurationSecs: info.durationSecs,
    );

    String? audioUrl = parsed.audioStreamUrl;
    if (dedicatedAudioFuture != null) {
      final dedicated = await dedicatedAudioFuture;
      if (dedicated != null && dedicated.isNotEmpty) {
        audioUrl = dedicated;
      }
    }

    return ResolvedLessonMedia(
      qualities: parsed.qualities,
      defaultQuality: parsed.defaultQuality,
      audioStreamUrl: audioUrl,
      httpHeaders: headers,
      durationSecs: parsed.durationSecs,
      isAudioOnlySource: parsed.isAudioOnlySource,
    );
  }

  Future<String?> _resolveAudioPsignSafely({
    required String appId,
    required String fileId,
    required String audioPsign,
  }) async {
    try {
      final payload = await _fetchPlayInfoPayload(
        appId: appId,
        fileId: fileId,
        psign: audioPsign,
      );
      final parsed = _parsePlayInfoPayload(
        payload,
        headers: streamHeaders,
        fallbackDurationSecs: 0,
      );
      return parsed.audioStreamUrl ?? parsed.defaultQuality.url;
    } catch (_) {
      return null;
    }
  }

  static String _resolveAppId(LessonPlayInfo info) {
    final signAppId = info.videoSign?.appId.trim() ?? '';
    if (signAppId.isNotEmpty) return signAppId;
    final directAppId = info.appId?.trim() ?? '';
    if (directAppId.isNotEmpty) return directAppId;
    return defaultAppId;
  }

  /// Builds the official Tencent Cloud VOD PlayInfo v4 endpoint URI.
  static Uri buildPlayInfoUri({
    required String appId,
    required String fileId,
    String? psign,
    TencentVodSign? videoSign,
  }) {
    final query = <String, String>{};
    final trimmedPsign = psign?.trim() ?? '';
    if (trimmedPsign.isNotEmpty) {
      query['psign'] = trimmedPsign;
    } else if (videoSign != null) {
      if (videoSign.t.trim().isNotEmpty) query['t'] = videoSign.t.trim();
      if (videoSign.us.trim().isNotEmpty) query['us'] = videoSign.us.trim();
      if (videoSign.sign.trim().isNotEmpty) {
        query['sign'] = videoSign.sign.trim();
      }
    }
    return Uri.https(
      'playvideo.qcloud.com',
      '/getplayinfo/v4/${Uri.encodeComponent(appId)}/${Uri.encodeComponent(fileId)}',
      query.isEmpty ? null : query,
    );
  }

  Future<Map<String, dynamic>> _fetchPlayInfoPayload({
    required String appId,
    required String fileId,
    String? psign,
    TencentVodSign? videoSign,
  }) async {
    final uri = buildPlayInfoUri(
      appId: appId,
      fileId: fileId,
      psign: psign,
      videoSign: videoSign,
    );

    final requestHeaders = <String, String>{
      'Referer': referer,
      'Origin': defaultOrigin,
      'User-Agent': userAgent,
      'Accept': 'application/json, text/plain, */*',
    };

    VodHttpResponse response;
    try {
      response = await _httpFetcher(
        uri,
        headers: requestHeaders,
        timeout: timeout,
      );
    } on TimeoutException {
      throw const TencentVodResolveException('视频地址解析超时，请检查网络连接后重试');
    } on SocketException {
      throw const TencentVodResolveException('网络连接异常，无法获取课程视频地址');
    } on HttpException {
      throw const TencentVodResolveException('视频服务连接失败，请稍后重试');
    } catch (e) {
      if (e is TencentVodResolveException) rethrow;
      throw TencentVodResolveException('获取课程视频信息失败：$e');
    }

    Map<String, dynamic>? jsonMap;
    if (response.body.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(response.body);
        if (decoded is Map) {
          jsonMap = Map<String, dynamic>.from(decoded);
        }
      } catch (_) {
        if (response.statusCode == 200) {
          throw const TencentVodResolveException('视频播放信息格式异常，请稍后重试');
        }
      }
    }

    if (response.statusCode != 200) {
      final apiCode = (jsonMap?['code'] as num?)?.toInt();
      final apiMsg = jsonMap?['message']?.toString().trim() ?? '';
      if (apiMsg.isNotEmpty) {
        throw TencentVodResolveException(
          _formatApiErrorMessage(apiCode ?? response.statusCode, apiMsg),
          code: apiCode ?? response.statusCode,
        );
      }
      throw TencentVodResolveException(
        '腾讯云点播请求失败（HTTP ${response.statusCode}）',
        code: response.statusCode,
      );
    }

    if (jsonMap == null) {
      throw const TencentVodResolveException('视频播放信息为空，请稍后重试');
    }

    final code = (jsonMap['code'] as num?)?.toInt() ?? 0;
    if (code != 0) {
      final msg = jsonMap['message']?.toString().trim() ?? '';
      throw TencentVodResolveException(
        _formatApiErrorMessage(code, msg),
        code: code,
      );
    }

    return jsonMap;
  }

  static String _formatApiErrorMessage(int code, String rawMessage) {
    if (code == 4001 ||
        code == 10008 ||
        rawMessage.toLowerCase().contains('expired') ||
        rawMessage.toLowerCase().contains('signature') ||
        rawMessage.contains('签名') ||
        rawMessage.contains('过期')) {
      return '视频播放签名已过期或无效，请刷新课时重试（错误码：$code）';
    }
    if (code == 4003 ||
        rawMessage.toLowerCase().contains('not exist') ||
        rawMessage.contains('不存在')) {
      return '未找到对应的课程视频资源（错误码：$code）';
    }
    if (rawMessage.isNotEmpty) {
      return '视频解析失败：$rawMessage（错误码：$code）';
    }
    return '视频解析失败（错误码：$code）';
  }

  /// Injects Tencent Cloud VOD SimpleAES `drmToken` into an HLS `.m3u8` URL
  /// following the official `voddrm.token.{drmToken}.{filename}.m3u8` path
  /// convention (or query fallback for non-m3u8 URLs), enabling native
  /// `libmpv` / FFmpeg AES-128 `#EXT-X-KEY` decryption.
  static String applySimpleAesDrmToken(String rawUrl, String? drmToken) {
    final trimmedUrl = rawUrl.trim();
    final token = drmToken?.trim() ?? '';
    if (trimmedUrl.isEmpty || token.isEmpty) {
      return trimmedUrl;
    }
    if (trimmedUrl.contains('voddrm.token.')) {
      return trimmedUrl;
    }

    final uri = Uri.tryParse(trimmedUrl);
    if (uri == null || !uri.hasAuthority) {
      return trimmedUrl;
    }

    final segments = List<String>.from(uri.pathSegments);
    if (segments.isNotEmpty &&
        segments.last.toLowerCase().endsWith('.m3u8')) {
      segments[segments.length - 1] = 'voddrm.token.$token.${segments.last}';
      return uri.replace(pathSegments: segments).toString();
    }

    final updatedQuery = Map<String, String>.from(uri.queryParameters);
    updatedQuery.putIfAbsent('token', () => token);
    return uri.replace(queryParameters: updatedQuery).toString();
  }

  /// Rewrites relative media/key URIs and propagates `drmToken` inside an HLS
  /// `.m3u8` manifest when manual playlist rewriting is required.
  static String rewriteHlsPlaylistWithDrmToken(
    String playlistContent, {
    required Uri playlistUri,
    String? drmToken,
  }) {
    final token = drmToken?.trim() ?? '';
    final lines = const LineSplitter().convert(playlistContent);
    final out = StringBuffer();

    String resolveRef(String rawRef) {
      final resolved = playlistUri.resolve(rawRef.trim()).toString();
      if (token.isEmpty) return resolved;
      if (resolved.toLowerCase().contains('.m3u8')) {
        return applySimpleAesDrmToken(resolved, token);
      }
      final u = Uri.tryParse(resolved);
      if (u == null) return resolved;
      if (u.queryParameters.containsKey('token')) return resolved;
      final q = Map<String, String>.from(u.queryParameters)..['token'] = token;
      return u.replace(queryParameters: q).toString();
    }

    final keyUriPattern = RegExp(r'URI="([^"]+)"');
    for (final line in lines) {
      final trimmed = line.trim();
      if (trimmed.startsWith('#EXT-X-KEY:') && keyUriPattern.hasMatch(line)) {
        final rewritten = line.replaceAllMapped(
          keyUriPattern,
          (m) => 'URI="${resolveRef(m.group(1)!)}"',
        );
        out.writeln(rewritten);
      } else if (trimmed.isNotEmpty && !trimmed.startsWith('#')) {
        out.writeln(resolveRef(trimmed));
      } else {
        out.writeln(line);
      }
    }
    return out.toString();
  }

  static bool _isSupportedHlsAesDrmType(String? rawType) {
    if (rawType == null) return true;
    final norm = rawType.trim().toLowerCase().replaceAll('_', '-');
    if (norm.isEmpty) return true;
    return norm == 'simpleaes' ||
        norm == 'simple-aes' ||
        norm == 'aes-128' ||
        norm == 'aes128' ||
        norm == 'hls-aes-128' ||
        norm == 'hls-aes' ||
        norm == 'plain' ||
        norm == 'none';
  }

  ResolvedLessonMedia _parsePlayInfoPayload(
    Map<String, dynamic> root, {
    required Map<String, String> headers,
    required int fallbackDurationSecs,
  }) {
    final media = _asMap(root['media']);
    final videoInfo = _asMap(root['videoInfo']);

    // Extract server-reported duration from v4 or v2 basicInfo / transcode items.
    int? serverDurationSecs = _extractPositiveInt(
          _asMap(media?['basicInfo'])?['duration'],
        ) ??
        _extractPositiveInt(
          _asMap(videoInfo?['basicInfo'])?['duration'],
        ) ??
        _extractPositiveInt(
          _asMap(media?['originalInfo'])?['duration'],
        ) ??
        _extractPositiveInt(
          _asMap(videoInfo?['sourceVideo'])?['duration'],
        );

    final candidates = <_RawQualityCandidate>[];
    String? masterUrl;
    String? extractedAudioUrl;
    String? unsupportedDrmType;

    // 1. Parse v4 `media.transcodeInfo.transcodeList` and v2 `videoInfo.transcodeList`
    // first so per-resolution URLs can also enrich `subStreams` if needed.
    final transcodeByHeight = <int, String>{};
    final transcodeLists = <List<dynamic>>[
      if (_asMap(media?['transcodeInfo'])?['transcodeList'] is List)
        _asMap(media?['transcodeInfo'])!['transcodeList'] as List<dynamic>,
      if (media?['transcodeList'] is List)
        media!['transcodeList'] as List<dynamic>,
      if (videoInfo?['transcodeList'] is List)
        videoInfo!['transcodeList'] as List<dynamic>,
    ];

    final transcodeCandidates = <_RawQualityCandidate>[];
    for (final list in transcodeLists) {
      for (final item in list) {
        final m = _asMap(item);
        if (m == null) continue;
        final url = m['url']?.toString().trim() ?? '';
        if (url.isEmpty) continue;

        serverDurationSecs ??= _extractPositiveInt(m['duration']);
        final width = _extractPositiveInt(m['width']) ?? 0;
        final height = _extractPositiveInt(m['height']) ?? 0;
        final bitrate = _extractPositiveInt(m['bitrate']) ?? 0;
        final container = m['container']?.toString().toLowerCase() ?? '';
        final isAudioItem = _isAudioStreamEntry(m, container: container);

        if (isAudioItem) {
          extractedAudioUrl ??= url;
          continue;
        }

        final shortSide = _shortDimension(width, height);
        if (shortSide > 0) {
          transcodeByHeight.putIfAbsent(shortSide, () => url);
        }
        transcodeCandidates.add(
          _RawQualityCandidate(
            id: m['definition']?.toString() ??
                'tc_${shortSide > 0 ? shortSide : bitrate}',
            url: url,
            width: width,
            height: height,
            bitrate: bitrate,
            resolutionName: m['resolutionName']?.toString() ??
                m['templateName']?.toString(),
          ),
        );
      }
    }

    // 2. Parse v4 `media.streamingInfo` (`plainOutput` & `drmOutput` + `drmToken`).
    final streamingInfo = _asMap(media?['streamingInfo']);
    final rootDrmToken = streamingInfo?['drmToken']?.toString().trim();

    final plainOutput = _asMap(streamingInfo?['plainOutput']);
    if (plainOutput != null) {
      final plainUrl = plainOutput['url']?.toString().trim() ?? '';
      if (plainUrl.isNotEmpty) {
        masterUrl = plainUrl;
      }
      _collectOutputSubStreams(
        outputMap: plainOutput,
        baseMasterUrl: plainUrl,
        drmToken: null,
        transcodeByHeight: transcodeByHeight,
        intoCandidates: candidates,
        onAudioUrl: (a) => extractedAudioUrl ??= a,
      );
    }

    // Parse `drmOutput` (can be either a List<Map> or a single Map in v4).
    if (masterUrl == null && streamingInfo != null) {
      final rawDrmOutput = streamingInfo['drmOutput'];
      final drmEntries = <Map<String, dynamic>>[];
      if (rawDrmOutput is List) {
        for (final item in rawDrmOutput) {
          final m = _asMap(item);
          if (m != null) drmEntries.add(m);
        }
      } else {
        final single = _asMap(rawDrmOutput);
        if (single != null) drmEntries.add(single);
      }

      for (final drmEntry in drmEntries) {
        final drmType = (drmEntry['type'] ?? drmEntry['drmType'])?.toString();
        if (!_isSupportedHlsAesDrmType(drmType)) {
          unsupportedDrmType ??= drmType?.trim();
          continue;
        }
        final entryToken =
            drmEntry['drmToken']?.toString().trim() ?? rootDrmToken;
        final rawDrmUrl = drmEntry['url']?.toString().trim() ?? '';
        final tokenizedMaster = rawDrmUrl.isNotEmpty
            ? applySimpleAesDrmToken(rawDrmUrl, entryToken)
            : '';
        if (tokenizedMaster.isNotEmpty) {
          masterUrl ??= tokenizedMaster;
        }
        _collectOutputSubStreams(
          outputMap: drmEntry,
          baseMasterUrl: rawDrmUrl,
          drmToken: entryToken,
          transcodeByHeight: transcodeByHeight,
          intoCandidates: candidates,
          onAudioUrl: (a) => extractedAudioUrl ??= a,
        );
        if (masterUrl != null) break;
      }
    }

    // 3. Fallback to v2 `videoInfo.masterPlayList` or transcode / original streams.
    if (masterUrl == null) {
      final v2Master =
          _asMap(videoInfo?['masterPlayList'])?['url']?.toString().trim() ?? '';
      if (v2Master.isNotEmpty) {
        masterUrl = v2Master;
      }
    }

    if (candidates.isEmpty && transcodeCandidates.isNotEmpty) {
      candidates.addAll(transcodeCandidates);
    }

    if (masterUrl == null && candidates.isEmpty) {
      final origUrl = _asMap(media?['originalInfo'])?['url']?.toString().trim() ??
          _asMap(videoInfo?['sourceVideo'])?['url']?.toString().trim() ??
          '';
      if (origUrl.isNotEmpty) {
        final origMap =
            _asMap(media?['originalInfo']) ?? _asMap(videoInfo?['sourceVideo'])!;
        final w = _extractPositiveInt(origMap['width']) ?? 0;
        final h = _extractPositiveInt(origMap['height']) ?? 0;
        final br = _extractPositiveInt(origMap['bitrate']) ?? 0;
        candidates.add(
          _RawQualityCandidate(
            id: 'original',
            url: origUrl,
            width: w,
            height: h,
            bitrate: br,
            resolutionName: '原画',
          ),
        );
      }
    }

    // If only audio stream was returned (e.g. audioVideoType == Audio or audioPsign).
    final audioVideoType = media?['audioVideoType']?.toString().toLowerCase() ?? '';
    if (masterUrl == null &&
        candidates.isEmpty &&
        extractedAudioUrl != null &&
        extractedAudioUrl!.isNotEmpty) {
      final audioQuality = LessonStreamQuality(
        id: 'vod-audio',
        label: '纯音频',
        url: extractedAudioUrl!,
        isAuto: true,
      );
      return ResolvedLessonMedia(
        qualities: <LessonStreamQuality>[audioQuality],
        defaultQuality: audioQuality,
        audioStreamUrl: extractedAudioUrl,
        httpHeaders: headers,
        durationSecs: serverDurationSecs ??
            (fallbackDurationSecs > 0 ? fallbackDurationSecs : null),
        isAudioOnlySource: true,
      );
    }

    if (masterUrl == null && candidates.isEmpty) {
      if (unsupportedDrmType != null && unsupportedDrmType.isNotEmpty) {
        throw TencentVodResolveException(
          '当前课时采用专有 DRM 加密（$unsupportedDrmType），暂不支持直接解码播放',
        );
      }
      throw const TencentVodResolveException('未获取到可播放的课程视频流地址');
    }

    // Sort video quality candidates from highest clarity to lowest clarity.
    candidates.sort((a, b) {
      final heightCmp = b.shortSide.compareTo(a.shortSide);
      if (heightCmp != 0) return heightCmp;
      final bitrateCmp = b.bitrate.compareTo(a.bitrate);
      if (bitrateCmp != 0) return bitrateCmp;
      return b.width.compareTo(a.width);
    });

    final qualities = <LessonStreamQuality>[];
    if (masterUrl != null && masterUrl.isNotEmpty) {
      qualities.add(
        LessonStreamQuality(
          id: 'auto',
          label: audioVideoType.contains('audio') && candidates.isEmpty
              ? '纯音频'
              : '自动',
          url: masterUrl,
          isAuto: true,
        ),
      );
    }

    final seenLabelsAndUrls = <String>{};
    for (var i = 0; i < candidates.length; i++) {
      final c = candidates[i];
      final label = formatQualityLabel(
        width: c.width,
        height: c.height,
        bitrate: c.bitrate,
        resolutionName: c.resolutionName,
      );
      final dedupeKey = '$label|${c.shortSide}|${c.url}';
      if (!seenLabelsAndUrls.add(dedupeKey)) continue;

      // Ensure unique labels if two distinct bitrates share the same resolution tier.
      var finalLabel = label;
      if (qualities.any((q) => q.label == finalLabel)) {
        if (c.bitrate > 0) {
          final mbps = (c.bitrate >= 10000
                  ? c.bitrate / 1000000.0
                  : c.bitrate / 1000.0)
              .toStringAsFixed(1);
          finalLabel = '$label (${mbps}M)';
        } else {
          finalLabel = '$label #${i + 1}';
        }
      }

      qualities.add(
        LessonStreamQuality(
          id: c.id.isNotEmpty ? c.id : 'q_${c.shortSide}_${c.bitrate}_$i',
          label: finalLabel,
          url: c.url,
          width: c.width,
          height: c.height,
          bitrate: c.bitrate,
        ),
      );
    }

    final defaultQuality = qualities.first;
    final effectiveDuration = serverDurationSecs ??
        (fallbackDurationSecs > 0 ? fallbackDurationSecs : null);

    return ResolvedLessonMedia(
      qualities: List<LessonStreamQuality>.unmodifiable(qualities),
      defaultQuality: defaultQuality,
      audioStreamUrl: extractedAudioUrl,
      httpHeaders: headers,
      durationSecs: effectiveDuration,
    );
  }

  void _collectOutputSubStreams({
    required Map<String, dynamic> outputMap,
    required String baseMasterUrl,
    required String? drmToken,
    required Map<int, String> transcodeByHeight,
    required List<_RawQualityCandidate> intoCandidates,
    required void Function(String audioUrl) onAudioUrl,
  }) {
    final rawSubStreams = outputMap['subStreams'];
    if (rawSubStreams is! List) return;

    final baseUri =
        baseMasterUrl.isNotEmpty ? Uri.tryParse(baseMasterUrl) : null;
    final tokenizedMaster = baseMasterUrl.isNotEmpty
        ? applySimpleAesDrmToken(baseMasterUrl, drmToken)
        : '';

    for (var i = 0; i < rawSubStreams.length; i++) {
      final sub = _asMap(rawSubStreams[i]);
      if (sub == null) continue;

      final type = sub['type']?.toString().trim().toLowerCase() ?? '';
      final width = _extractPositiveInt(sub['width']) ?? 0;
      final height = _extractPositiveInt(sub['height']) ?? 0;
      final bitrate = _extractPositiveInt(sub['bitrate']) ?? 0;
      String rawSubUrl = sub['url']?.toString().trim() ?? '';

      if (rawSubUrl.isNotEmpty &&
          baseUri != null &&
          !rawSubUrl.startsWith('http://') &&
          !rawSubUrl.startsWith('https://')) {
        rawSubUrl = baseUri.resolve(rawSubUrl).toString();
      }
      if (rawSubUrl.isNotEmpty && drmToken != null && drmToken.isNotEmpty) {
        rawSubUrl = applySimpleAesDrmToken(rawSubUrl, drmToken);
      }

      if (type == 'audio' || _isAudioStreamEntry(sub)) {
        if (rawSubUrl.isNotEmpty) {
          onAudioUrl(rawSubUrl);
        }
        continue;
      }

      final shortSide = _shortDimension(width, height);
      final effectiveUrl = rawSubUrl.isNotEmpty
          ? rawSubUrl
          : (drmToken == null || drmToken.isEmpty
              ? (transcodeByHeight[shortSide] ?? tokenizedMaster)
              : tokenizedMaster);
      if (effectiveUrl.isEmpty) continue;

      intoCandidates.add(
        _RawQualityCandidate(
          id: sub['id']?.toString() ??
              sub['definition']?.toString() ??
              'sub_${shortSide > 0 ? shortSide : i}',
          url: effectiveUrl,
          width: width,
          height: height,
          bitrate: bitrate,
          resolutionName: sub['resolutionName']?.toString() ??
              sub['name']?.toString(),
        ),
      );
    }
  }

  /// Formats a human-readable Chinese stream quality label from resolution or
  /// bitrate metadata.
  static String formatQualityLabel({
    int width = 0,
    int height = 0,
    int bitrate = 0,
    String? resolutionName,
  }) {
    final shortSide = _shortDimension(width, height);
    if (shortSide >= 2160) return '4K 超高清';
    if (shortSide >= 1440) return '2K 超清';
    if (shortSide >= 1080) return '1080P 超清';
    if (shortSide >= 720) return '720P 高清';
    if (shortSide >= 540) return '540P 标清';
    if (shortSide >= 480) return '480P 标清';
    if (shortSide >= 360) return '360P 流畅';
    if (shortSide > 0) return '${shortSide}P 极速';

    final normName = resolutionName?.trim().toUpperCase() ?? '';
    switch (normName) {
      case '4K':
      case 'UHD':
        return '4K 超高清';
      case '2K':
      case 'QHD':
        return '2K 超清';
      case 'FHD':
      case 'FULLHD':
        return '1080P 超清';
      case 'HD':
        return '720P 高清';
      case 'SD':
        return '540P 标清';
      case 'FLU':
      case 'LD':
        return '360P 流畅';
      case '原画':
        return '原画';
    }

    // Normalize kbps vs bps bitrates.
    final bps = bitrate > 0 && bitrate < 20000 ? bitrate * 1000 : bitrate;
    if (bps >= 2000000) return '1080P 超清';
    if (bps >= 1000000) return '720P 高清';
    if (bps >= 550000) return '540P 标清';
    if (bps > 0) return '360P 流畅';
    return '高清';
  }

  static int _shortDimension(int width, int height) {
    if (width > 0 && height > 0) return min(width, height);
    return max(width, height);
  }

  static bool _isAudioStreamEntry(
    Map<String, dynamic> m, {
    String container = '',
  }) {
    final type = m['type']?.toString().trim().toLowerCase() ?? '';
    if (type == 'audio') return true;
    if (container == 'mp3' || container == 'm4a' || container == 'aac') {
      return true;
    }
    final width = _extractPositiveInt(m['width']) ?? 0;
    final height = _extractPositiveInt(m['height']) ?? 0;
    final vcodec = m['vcodec']?.toString().trim().toLowerCase() ?? '';
    final acodec = m['acodec']?.toString().trim().toLowerCase() ?? '';
    if (width == 0 &&
        height == 0 &&
        (vcodec == 'none' || vcodec.isEmpty) &&
        acodec.isNotEmpty) {
      return true;
    }
    final url = m['url']?.toString().toLowerCase() ?? '';
    if (width == 0 &&
        height == 0 &&
        (url.contains('.mp3') || url.contains('.m4a'))) {
      return true;
    }
    return false;
  }

  static Map<String, dynamic>? _asMap(dynamic raw) {
    if (raw is Map<String, dynamic>) return raw;
    if (raw is Map) return Map<String, dynamic>.from(raw);
    return null;
  }

  static int? _extractPositiveInt(dynamic raw) {
    if (raw is int) return raw > 0 ? raw : null;
    if (raw is num) {
      final v = raw.round();
      return v > 0 ? v : null;
    }
    if (raw is String) {
      final parsed = num.tryParse(raw.trim())?.round();
      return (parsed != null && parsed > 0) ? parsed : null;
    }
    return null;
  }

  static Future<VodHttpResponse> _defaultHttpFetcher(
    Uri uri, {
    required Map<String, String> headers,
    Duration timeout = const Duration(seconds: 12),
  }) async {
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final request = await client.getUrl(uri).timeout(timeout);
      headers.forEach((key, value) {
        request.headers.set(key, value);
      });
      final response = await request.close().timeout(timeout);
      final body = await utf8.decoder.bind(response).join().timeout(timeout);
      final respHeaders = <String, String>{};
      response.headers.forEach((name, values) {
        if (values.isNotEmpty) {
          respHeaders[name] = values.join(', ');
        }
      });
      return VodHttpResponse(
        statusCode: response.statusCode,
        body: body,
        headers: respHeaders,
      );
    } finally {
      client.close(force: true);
    }
  }
}

class _RawQualityCandidate {
  const _RawQualityCandidate({
    required this.id,
    required this.url,
    required this.width,
    required this.height,
    required this.bitrate,
    this.resolutionName,
  });

  final String id;
  final String url;
  final int width;
  final int height;
  final int bitrate;
  final String? resolutionName;

  int get shortSide => (width > 0 && height > 0)
      ? min(width, height)
      : max(width, height);
}
