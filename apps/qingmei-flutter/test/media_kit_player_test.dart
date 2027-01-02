import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qingmei/core/models/models.dart';
import 'package:qingmei/core/player/player.dart';
import 'package:qingmei/core/theme/cupertino_theme.dart';
import 'package:qingmei/core/theme/qingmei_theme.dart';
import 'package:qingmei/cupertino/widgets/cupertino_lesson_player.dart';
import 'package:qingmei/widgets/lesson_player_widget.dart';

void main() {
  group('TencentVodResolver Unit Tests (Offline Mock HTTP)', () {
    test(
      'Resolves direct video + optional audio streams with Zhuma Referer headers',
      () async {
        var httpCalls = 0;
        final resolver = TencentVodResolver(
          httpFetcher: (uri, {required headers, timeout = const Duration(seconds: 12)}) async {
            httpCalls += 1;
            throw StateError('Direct streams must not hit network HTTP fetcher');
          },
        );

        const directVideoAndAudio = LessonPlayInfo(
          lessonId: 'L-direct-1',
          title: '公开课直链 HLS',
          playUrl: 'https://cdn.example.com/course/stream.m3u8',
          audioUrl: 'https://cdn.example.com/course/audio.mp3',
          durationSecs: 960,
          supportsAudioOnly: true,
        );

        final resolved = await resolver.resolve(directVideoAndAudio);
        expect(httpCalls, 0);
        expect(resolved.primaryUrl, 'https://cdn.example.com/course/stream.m3u8');
        expect(resolved.audioStreamUrl, 'https://cdn.example.com/course/audio.mp3');
        expect(resolved.isAudioOnlySource, isFalse);
        expect(resolved.durationSecs, 960);
        expect(resolved.qualities, hasLength(1));
        expect(resolved.defaultQuality.isAuto, isTrue);
        expect(resolved.defaultQuality.label, '自动');
        expect(resolved.httpHeaders['Referer'], 'https://www.zhumavip.com/');
        expect(resolved.httpHeaders['Origin'], 'https://www.zhumavip.com');
        expect(resolved.httpHeaders['User-Agent'], isNotEmpty);

        const directPureAudio = LessonPlayInfo(
          lessonId: 'L-direct-audio',
          title: '纯音频导学',
          audioUrl: 'https://cdn.example.com/course/only-audio.m4a',
          durationSecs: 420,
        );
        final resolvedAudio = await resolver.resolve(directPureAudio);
        expect(httpCalls, 0);
        expect(resolvedAudio.isAudioOnlySource, isTrue);
        expect(resolvedAudio.primaryUrl, 'https://cdn.example.com/course/only-audio.m4a');
        expect(resolvedAudio.audioStreamUrl, 'https://cdn.example.com/course/only-audio.m4a');
        expect(resolvedAudio.defaultQuality.label, '纯音频');
      },
    );

    test(
      'Parses getplayinfo/v4 plainOutput multi-bitrate subStreams sorted highest-to-lowest + audioPsign',
      () async {
        final requestedUris = <Uri>[];
        final requestedHeaders = <Map<String, String>>[];

        final resolver = TencentVodResolver(
          httpFetcher: (uri, {required headers, timeout = const Duration(seconds: 12)}) async {
            requestedUris.add(uri);
            requestedHeaders.add(headers);
            final psign = uri.queryParameters['psign'];
            if (psign == 'audio.jwt.token') {
              return VodHttpResponse(
                statusCode: 200,
                body: jsonEncode({
                  'code': 0,
                  'media': {
                    'audioVideoType': 'Audio',
                    'basicInfo': {'duration': 1850},
                    'streamingInfo': {
                      'plainOutput': {
                        'url': 'https://1256142582.vod2.myqcloud.com/vod/audio_only.m3u8',
                        'subStreams': [
                          {
                            'type': 'audio',
                            'url': 'audio_128k.m3u8',
                            'bitrate': 128000,
                          },
                        ],
                      },
                    },
                  },
                }),
              );
            }

            return VodHttpResponse(
              statusCode: 200,
              body: jsonEncode({
                'code': 0,
                'media': {
                  'basicInfo': {'duration': 1850},
                  'streamingInfo': {
                    'plainOutput': {
                      'url': 'https://1256142582.vod2.myqcloud.com/vod/master.m3u8',
                      'subStreams': [
                        {
                          'id': 'v360',
                          'type': 'video',
                          'width': 640,
                          'height': 360,
                          'bitrate': 450000,
                          'url': 'v_360p.m3u8',
                        },
                        {
                          'id': 'v1080',
                          'type': 'video',
                          'width': 1920,
                          'height': 1080,
                          'bitrate': 2600000,
                          'url': 'v_1080p.m3u8',
                        },
                        {
                          'id': 'v540',
                          'type': 'video',
                          'width': 960,
                          'height': 540,
                          'bitrate': 850000,
                          'url': 'v_540p.m3u8',
                        },
                        {
                          'id': 'v720',
                          'type': 'video',
                          'width': 1280,
                          'height': 720,
                          'bitrate': 1400000,
                          'url': 'https://1256142582.vod2.myqcloud.com/vod/v_720p.m3u8',
                        },
                      ],
                    },
                  },
                },
              }),
            );
          },
        );

        const info = LessonPlayInfo(
          lessonId: 'L-vod-plain',
          title: '刑法分则精讲',
          fileId: '387702300000000888',
          psign: 'video.jwt.token',
          audioPsign: 'audio.jwt.token',
          durationSecs: 1800,
        );

        final resolved = await resolver.resolve(info);
        expect(requestedUris, hasLength(2));
        expect(
          requestedUris.first.toString(),
          'https://playvideo.qcloud.com/getplayinfo/v4/1256142582/387702300000000888?psign=video.jwt.token',
        );
        expect(requestedHeaders.first['Referer'], 'https://www.zhumavip.com/');

        expect(resolved.durationSecs, 1850);
        expect(
          resolved.qualities.map((q) => q.label).toList(),
          ['自动', '1080P 超清', '720P 高清', '540P 标清', '360P 流畅'],
        );
        expect(
          resolved.qualities.map((q) => q.shortLabel).toList(),
          ['自动', '1080P', '720P', '540P', '360P'],
        );
        expect(
          resolved.qualities[1].url,
          'https://1256142582.vod2.myqcloud.com/vod/v_1080p.m3u8',
        );
        expect(
          resolved.audioStreamUrl,
          'https://1256142582.vod2.myqcloud.com/vod/audio_128k.m3u8',
        );
      },
    );

    test(
      'Parses drmOutput + SimpleAES drmToken, rewrites HLS manifest, and rejects proprietary DRM',
      () async {
        final resolver = TencentVodResolver(
          httpFetcher: (uri, {required headers, timeout = const Duration(seconds: 12)}) async {
            expect(uri.queryParameters['t'], '6953a100');
            expect(uri.queryParameters['us'], 'nonce1');
            expect(uri.queryParameters['sign'], 'sig1');
            return VodHttpResponse(
              statusCode: 200,
              body: jsonEncode({
                'code': 0,
                'media': {
                  'basicInfo': {'duration': 1200},
                  'streamingInfo': {
                    'drmToken': 'tok_aes_999',
                    'drmOutput': [
                      {
                        'type': 'SimpleAES',
                        'url': 'https://1256142582.vod2.myqcloud.com/drm/master.m3u8',
                        'subStreams': [
                          {
                            'type': 'video',
                            'width': 1920,
                            'height': 1080,
                            'bitrate': 2200000,
                            'url': 'sub_1080.m3u8',
                          },
                          {
                            'type': 'video',
                            'width': 1280,
                            'height': 720,
                            'bitrate': 1200000,
                            'url': 'sub_720.m3u8',
                          },
                        ],
                      },
                    ],
                  },
                },
              }),
            );
          },
        );

        const drmInfo = LessonPlayInfo(
          lessonId: 'L-vod-drm',
          fileId: '387702300000001234',
          videoSign: TencentVodSign(
            appId: '1256142582',
            t: '6953a100',
            us: 'nonce1',
            sign: 'sig1',
          ),
        );

        final resolved = await resolver.resolve(drmInfo);
        expect(
          resolved.primaryUrl,
          'https://1256142582.vod2.myqcloud.com/drm/voddrm.token.tok_aes_999.master.m3u8',
        );
        expect(
          resolved.qualities[1].url,
          'https://1256142582.vod2.myqcloud.com/drm/voddrm.token.tok_aes_999.sub_1080.m3u8',
        );

        // Verify HLS playlist key & segment token propagation helper
        const rawManifest = '#EXTM3U\n'
            '#EXT-X-VERSION:3\n'
            '#EXT-X-KEY:METHOD=AES-128,URI="getkey?edk=abc",IV=0x00000000000000000000000000000001\n'
            '#EXTINF:10.0,\n'
            'seg_001.ts\n'
            'child.m3u8\n';
        final rewritten = TencentVodResolver.rewriteHlsPlaylistWithDrmToken(
          rawManifest,
          playlistUri: Uri.parse('https://1256142582.vod2.myqcloud.com/drm/master.m3u8'),
          drmToken: 'tok_aes_999',
        );
        expect(
          rewritten,
          contains('URI="https://1256142582.vod2.myqcloud.com/drm/getkey?edk=abc&token=tok_aes_999"'),
        );
        expect(
          rewritten,
          contains('https://1256142582.vod2.myqcloud.com/drm/seg_001.ts?token=tok_aes_999'),
        );
        expect(
          rewritten,
          contains('https://1256142582.vod2.myqcloud.com/drm/voddrm.token.tok_aes_999.child.m3u8'),
        );

        // Proprietary DRM (e.g. Widevine) produces clear Chinese diagnostic error
        final widevineResolver = TencentVodResolver(
          httpFetcher: (uri, {required headers, timeout = const Duration(seconds: 12)}) async =>
              VodHttpResponse(
            statusCode: 200,
            body: jsonEncode({
              'code': 0,
              'media': {
                'streamingInfo': {
                  'drmOutput': [
                    {
                      'type': 'Widevine',
                      'url': 'https://1256142582.vod2.myqcloud.com/wv/stream.mpd',
                    },
                  ],
                },
              },
            }),
          ),
        );
        await expectLater(
          widevineResolver.resolve(drmInfo),
          throwsA(
            isA<TencentVodResolveException>().having(
              (e) => e.message,
              'message',
              contains('Widevine'),
            ),
          ),
        );
      },
    );

    test(
      'Falls back cleanly to transcodeInfo / v2 videoInfo and handles audio-only VOD assets',
      () async {
        final v2Resolver = TencentVodResolver(
          httpFetcher: (uri, {required headers, timeout = const Duration(seconds: 12)}) async =>
              VodHttpResponse(
            statusCode: 200,
            body: jsonEncode({
              'code': 0,
              'videoInfo': {
                'basicInfo': {'duration': 750},
                'masterPlayList': {
                  'url': 'https://vod2.example.com/v2/master.m3u8',
                },
                'transcodeList': [
                  {
                    'definition': '20',
                    'url': 'https://vod2.example.com/v2/360p.mp4',
                    'width': 640,
                    'height': 360,
                    'bitrate': 400000,
                  },
                  {
                    'definition': '40',
                    'url': 'https://vod2.example.com/v2/720p.mp4',
                    'width': 1280,
                    'height': 720,
                    'bitrate': 1300000,
                  },
                  {
                    'definition': 'audio',
                    'url': 'https://vod2.example.com/v2/audio.m4a',
                    'container': 'm4a',
                    'width': 0,
                    'height': 0,
                  },
                ],
              },
            }),
          ),
        );

        const info = LessonPlayInfo(
          lessonId: 'L-v2',
          fileId: 'file_v2_01',
          psign: 'v2.jwt',
        );
        final resolved = await v2Resolver.resolve(info);
        expect(resolved.primaryUrl, 'https://vod2.example.com/v2/master.m3u8');
        expect(
          resolved.qualities.map((q) => q.label).toList(),
          ['自动', '720P 高清', '360P 流畅'],
        );
        expect(resolved.audioStreamUrl, 'https://vod2.example.com/v2/audio.m4a');
        expect(resolved.durationSecs, 750);

        // Audio-only VOD (only audioPsign provided)
        const audioOnlyVod = LessonPlayInfo(
          lessonId: 'L-vod-audio-only',
          fileId: 'file_audio_01',
          audioPsign: 'only.audio.jwt',
        );
        final resolvedAudioVod = await v2Resolver.resolve(audioOnlyVod);
        expect(resolvedAudioVod.isAudioOnlySource, isTrue);
        expect(resolvedAudioVod.defaultQuality.label, '纯音频');
        expect(resolvedAudioVod.audioStreamUrl, 'https://vod2.example.com/v2/audio.m4a');
      },
    );

    test(
      'Surfaces clear Chinese diagnostics on unplayable info, network errors, and VOD API error codes',
      () async {
        final okResolver = TencentVodResolver(
          httpFetcher: (uri, {required headers, timeout = const Duration(seconds: 12)}) async =>
              const VodHttpResponse(statusCode: 200, body: '{}'),
        );
        await expectLater(
          okResolver.resolve(const LessonPlayInfo(lessonId: 'empty')),
          throwsA(
            isA<TencentVodResolveException>().having(
              (e) => e.message,
              'message',
              contains('暂无可播放的视频源'),
            ),
          ),
        );

        const sampleVod = LessonPlayInfo(
          lessonId: 'L-err',
          fileId: 'f-err',
          psign: 'expired.jwt',
        );

        final timeoutResolver = TencentVodResolver(
          httpFetcher: (uri, {required headers, timeout = const Duration(seconds: 12)}) async {
            throw TimeoutException('timed out');
          },
        );
        await expectLater(
          timeoutResolver.resolve(sampleVod),
          throwsA(
            isA<TencentVodResolveException>().having(
              (e) => e.message,
              'message',
              contains('超时'),
            ),
          ),
        );

        final socketResolver = TencentVodResolver(
          httpFetcher: (uri, {required headers, timeout = const Duration(seconds: 12)}) async {
            throw const SocketException('offline');
          },
        );
        await expectLater(
          socketResolver.resolve(sampleVod),
          throwsA(
            isA<TencentVodResolveException>().having(
              (e) => e.message,
              'message',
              contains('网络连接异常'),
            ),
          ),
        );

        final expiredSignResolver = TencentVodResolver(
          httpFetcher: (uri, {required headers, timeout = const Duration(seconds: 12)}) async =>
              VodHttpResponse(
            statusCode: 200,
            body: jsonEncode({
              'code': 10008,
              'message': 'psign signature expired',
            }),
          ),
        );
        await expectLater(
          expiredSignResolver.resolve(sampleVod),
          throwsA(
            isA<TencentVodResolveException>()
                .having((e) => e.code, 'code', 10008)
                .having((e) => e.message, 'message', contains('签名已过期')),
          ),
        );

        final http502Resolver = TencentVodResolver(
          httpFetcher: (uri, {required headers, timeout = const Duration(seconds: 12)}) async =>
              const VodHttpResponse(statusCode: 502, body: 'Bad Gateway'),
        );
        await expectLater(
          http502Resolver.resolve(sampleVod),
          throwsA(
            isA<TencentVodResolveException>()
                .having((e) => e.code, 'code', 502)
                .having((e) => e.message, 'message', contains('HTTP 502')),
          ),
        );
      },
    );
  });

  group('QingMeiLessonPlayerController & LessonMediaKitSession Headless Engine Tests', () {
    test(
      'QingMeiLessonPlayerController attach/detach owner & callback identity safety and negative seek clamping',
      () async {
        final ctrl = QingMeiLessonPlayerController();
        expect(ctrl.isAttached, isFalse);

        final ownerA = Object();
        final ownerB = Object();
        final seeksA = <int>[];
        final seeksB = <int>[];
        var pausedA = 0;
        var pausedB = 0;

        Future<void> onSeekA(int s) async => seeksA.add(s);
        Future<void> onPauseA() async => pausedA += 1;
        Future<void> onSeekB(int s) async => seeksB.add(s);
        Future<void> onPauseB() async => pausedB += 1;

        ctrl.attach(owner: ownerA, onSeek: onSeekA, onPause: onPauseA);
        expect(ctrl.isAttached, isTrue);

        await ctrl.seekTo(-25);
        expect(ctrl.currentPositionSecs, 0);
        expect(seeksA, [0]);

        // Re-attaching with ownerB replaces ownerA; stale ownerA detach MUST NOT clobber ownerB!
        ctrl.attach(owner: ownerB, onSeek: onSeekB, onPause: onPauseB);
        ctrl.detach(owner: ownerA);
        expect(ctrl.isAttached, isTrue);

        // Stale callback-reference detach from ownerA also MUST NOT clobber ownerB!
        ctrl.detach(onSeek: onSeekA, onPause: onPauseA);
        expect(ctrl.isAttached, isTrue);

        await ctrl.seekTo(135);
        await ctrl.pause();
        expect(seeksB, [135]);
        expect(pausedB, 1);
        expect(pausedA, 0);

        ctrl.detach(owner: ownerB);
        expect(ctrl.isAttached, isFalse);
      },
    );

    test(
      'LessonMediaKitSession runs safely headless under FLUTTER_TEST with full playback, quality, audio-only, switch & heartbeat lifecycle',
      () async {
        var shouldFailResolve = true;
        final mockResolver = TencentVodResolver(
          httpFetcher: (uri, {required headers, timeout = const Duration(seconds: 12)}) async {
            if (shouldFailResolve) {
              throw const TencentVodResolveException('模拟网络超时');
            }
            return VodHttpResponse(
              statusCode: 200,
              body: jsonEncode({
                'code': 0,
                'media': {
                  'basicInfo': {'duration': 600},
                  'streamingInfo': {
                    'plainOutput': {
                      'url': 'https://vod.test/master.m3u8',
                      'subStreams': [
                        {
                          'id': 'q1080',
                          'type': 'video',
                          'width': 1920,
                          'height': 1080,
                          'bitrate': 2400000,
                          'url': 'https://vod.test/1080p.m3u8',
                        },
                        {
                          'id': 'q720',
                          'type': 'video',
                          'width': 1280,
                          'height': 720,
                          'bitrate': 1200000,
                          'url': 'https://vod.test/720p.m3u8',
                        },
                      ],
                    },
                  },
                },
              }),
            );
          },
        );

        final ctrl = QingMeiLessonPlayerController();
        final reportedPositions = <int>[];
        final heartbeats = <({
          String tag,
          int pos,
          int dur,
          double rate,
          bool paused,
          bool ended,
        })>[];

        const lesson1 = LessonPlayInfo(
          lessonId: 'L-session-1',
          title: '行政法第一讲',
          fileId: 'f_session_1',
          psign: 'jwt.1',
          lastPlayPosition: 80,
          durationSecs: 600,
          supportsAudioOnly: true,
        );

        final session = LessonMediaKitSession(
          playInfo: lesson1,
          controller: ctrl,
          resolver: mockResolver,
          autoInitialize: false,
          onPositionChanged: reportedPositions.add,
          onHeartbeat: ({
            required positionSecs,
            required durationSecs,
            required playbackRate,
            required isPaused,
            required isEnded,
            required viewTimeMs,
          }) {
            heartbeats.add((
              tag: 'lesson1',
              pos: positionSecs,
              dur: durationSecs,
              rate: playbackRate,
              paused: isPaused,
              ended: isEnded,
            ));
          },
        );

        expect(session.isHeadless, isTrue);
        expect(session.videoController, isNull);
        expect(session.player, isNull);
        expect(ctrl.isAttached, isTrue);

        // 1. Initial resolve error & retry() recovery
        await session.initialize();
        expect(session.errorNotifier.value, '模拟网络超时');

        shouldFailResolve = false;
        await session.retry();
        expect(session.errorNotifier.value, isNull);
        expect(session.preparingNotifier.value, isFalse);
        expect(session.positionSecs, 80);
        expect(session.durationSecs, 600);
        expect(session.qualitiesNotifier.value, hasLength(3));

        // 2. Play / pause / seek clamping via session & controller
        await ctrl.play();
        expect(session.playingNotifier.value, isTrue);

        await ctrl.seekTo(9999);
        expect(session.positionSecs, 600);
        expect(ctrl.currentPositionSecs, 600);

        await ctrl.seekTo(-50);
        expect(session.positionSecs, 0);

        await session.seekTo(150);
        expect(session.positionSecs, 150);
        expect(reportedPositions.last, 150);

        // 3. Playback speeds (0.5x..2.0x) and long-press speed boost restore
        for (final rate in kLessonPlaybackSpeeds) {
          await session.setSpeed(rate);
          expect(session.speedNotifier.value, rate);
        }
        await session.setSpeed(1.25);
        await session.startSpeedBoost(2.0);
        expect(session.speedBoostingNotifier.value, isTrue);
        expect(session.speedNotifier.value, 2.0);
        await session.endSpeedBoost();
        expect(session.speedBoostingNotifier.value, isFalse);
        expect(session.speedNotifier.value, 1.25);

        // 4. Volume & mute state machine
        await session.setVolume(65.0);
        expect(session.volumeNotifier.value, 65.0);
        expect(session.mutedNotifier.value, isFalse);
        await session.toggleMute();
        expect(session.mutedNotifier.value, isTrue);
        await session.toggleMute();
        expect(session.mutedNotifier.value, isFalse);
        expect(session.volumeNotifier.value, 65.0);

        // 5. Audio-only mode toggle & multi-bitrate quality selection
        await session.toggleAudioOnly();
        expect(session.audioOnlyNotifier.value, isTrue);
        final q720 = session.qualitiesNotifier.value
            .firstWhere((q) => q.label.contains('720P'));
        await session.selectQuality(q720);
        expect(session.activeQualityNotifier.value, q720);
        await session.toggleAudioOnly();
        expect(session.audioOnlyNotifier.value, isFalse);

        // 6. Pause emits non-ended heartbeat with updated rate
        await ctrl.pause();
        expect(session.playingNotifier.value, isFalse);
        expect(heartbeats, isNotEmpty);
        expect(heartbeats.last.pos, 150);
        expect(heartbeats.last.rate, 1.25);
        expect(heartbeats.last.paused, isTrue);
        expect(heartbeats.last.ended, isFalse);

        // 7. Lesson switching flushes previous lesson heartbeat and resets state
        await session.play();
        await session.seekTo(210);
        final switchedOldHeartbeats = <int>[];
        const lesson2 = LessonPlayInfo(
          lessonId: 'L-session-2',
          title: '行政法第二讲',
          playUrl: 'https://cdn.example.com/lesson2.mp4',
          lastPlayPosition: 30,
          durationSecs: 900,
        );
        await session.switchPlayInfo(
          lesson2,
          previousHeartbeatCallback: ({
            required positionSecs,
            required durationSecs,
            required playbackRate,
            required isPaused,
            required isEnded,
            required viewTimeMs,
          }) {
            expect(isPaused, isTrue);
            expect(isEnded, isFalse);
            switchedOldHeartbeats.add(positionSecs);
          },
        );
        expect(switchedOldHeartbeats, [210]);
        expect(session.positionSecs, 30);
        expect(session.durationSecs, 900);
        expect(ctrl.currentPositionSecs, 30);

        // 8. Clean idempotent dispose detaches controller and flushes exit heartbeat
        final hbBeforeDispose = heartbeats.length;
        session.dispose();
        session.dispose();
        expect(session.isDisposed, isTrue);
        expect(ctrl.isAttached, isFalse);
        expect(heartbeats.length, greaterThan(hbBeforeDispose));
        expect(heartbeats.last.pos, 30);
        expect(heartbeats.last.ended, isFalse);
      },
    );
  });

  group('LessonWatermarkOverlay Compliance Tests', () {
    testWidgets(
      'Shows waterSelfMark and waterThirdMark only when saleModel != 0, hidden when saleModel == 0',
      (tester) async {
        const dto = WaterMarkDto(
          waterSelfMark: true,
          waterThirdMark: true,
          phone: '138****8000',
        );

        // saleModel == 0 (free/open course) -> zero watermarks rendered
        await tester.pumpWidget(
          const Directionality(
            textDirection: TextDirection.ltr,
            child: SizedBox(
              width: 640,
              height: 360,
              child: LessonWatermarkOverlay(
                playInfo: LessonPlayInfo(
                  lessonId: 'L-free',
                  playUrl: 'https://cdn.example.com/free.mp4',
                  saleModel: 0,
                  waterMarkDto: dto,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey<String>('lesson_watermark_self')), findsNothing);
        expect(find.byKey(const ValueKey<String>('lesson_watermark_third')), findsNothing);
        expect(find.text('用户138****8000'), findsNothing);

        // saleModel != 0 (paid course) -> both static top-right and floating watermarks visible
        await tester.pumpWidget(
          const Directionality(
            textDirection: TextDirection.ltr,
            child: SizedBox(
              width: 640,
              height: 360,
              child: LessonWatermarkOverlay(
                playInfo: LessonPlayInfo(
                  lessonId: 'L-paid',
                  playUrl: 'https://cdn.example.com/paid.mp4',
                  saleModel: 1,
                  waterMarkDto: dto,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey<String>('lesson_watermark_self')), findsOneWidget);
        expect(find.byKey(const ValueKey<String>('lesson_watermark_third')), findsOneWidget);
        expect(find.text('用户138****8000'), findsNWidgets(2));
      },
    );
  });

  group('Material LessonPlayerWidget & CupertinoLessonPlayerWidget Widget Tests', () {
    testWidgets(
      'Material LessonPlayerWidget handles playable lesson, watermarks, keyboard shortcuts, and unplayable error state',
      (tester) async {
        final ctrl = QingMeiLessonPlayerController();
        final positions = <int>[];
        var timestampInserted = 0;

        const paidLesson = LessonPlayInfo(
          lessonId: 'L-mat-1',
          title: '民法物权编精讲',
          fileId: '387702300000009999',
          psign: 'video.jwt',
          audioPsign: 'audio.jwt',
          lastPlayPosition: 60,
          durationSecs: 600,
          saleModel: 1,
          supportsAudioOnly: true,
          waterMarkDto: WaterMarkDto(
            waterSelfMark: true,
            waterThirdMark: true,
            text: '青梅学员-139****1234',
          ),
        );

        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              theme: QingMeiTheme.light(),
              home: Scaffold(
                body: Column(
                  children: [
                    LessonPlayerWidget(
                      playInfo: paidLesson,
                      controller: ctrl,
                      onPositionChanged: positions.add,
                      onInsertTimestamp: () => timestampInserted += 1,
                    ),
                    const TextField(
                      decoration: InputDecoration(hintText: '笔记输入'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('01:00 / 10:00'), findsOneWidget);
        expect(find.text('青梅学员-139****1234'), findsNWidgets(2));

        // Study toolbar buttons: +15s, -15s, timestamp, pure-audio toggle
        await tester.tap(find.byTooltip('快进 15 秒'));
        await tester.pumpAndSettle();
        expect(find.text('01:15 / 10:00'), findsOneWidget);
        expect(positions.last, 75);

        await tester.tap(find.byTooltip('后退 15 秒'));
        await tester.pumpAndSettle();
        expect(find.text('01:00 / 10:00'), findsOneWidget);

        await tester.tap(find.text('记时间戳'));
        await tester.pumpAndSettle();
        expect(timestampInserted, 1);

        await tester.tap(find.text('纯音频'));
        await tester.pumpAndSettle();
        expect(find.text('纯音频中'), findsOneWidget);

        // Focused EditableText must NOT have its Arrow keys hijacked by player shortcuts
        await tester.tap(find.byType(TextField));
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump();
        expect(ctrl.currentPositionSecs, 60);

        // Unplayable LessonPlayInfo renders clean Chinese error state + retry button
        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              theme: QingMeiTheme.light(),
              home: const Scaffold(
                body: LessonPlayerWidget(
                  playInfo: LessonPlayInfo(
                    lessonId: 'L-unplayable',
                    title: '未配置视频源课时',
                  ),
                  compact: true,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('暂无可播放的视频源'), findsOneWidget);
        expect(find.text('重试'), findsOneWidget);
        expect(find.text('记时间戳'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'CupertinoLessonPlayerWidget renders in pure CupertinoApp with ZERO Material ancestors, toolbar actions, watermarks, compact & error states',
      (tester) async {
        final ctrl = QingMeiLessonPlayerController();
        final positions = <int>[];
        var timestampInserted = 0;

        const cupertinoLesson = LessonPlayInfo(
          lessonId: 'L-cup-1',
          title: '商经知高频考点',
          fileId: '387702300000005555',
          psign: 'video.jwt',
          audioPsign: 'audio.jwt',
          lastPlayPosition: 45,
          durationSecs: 600,
          saleModel: 2,
          supportsAudioOnly: true,
          waterMarkDto: WaterMarkDto(
            waterSelfMark: true,
            waterThirdMark: false,
            phone: '136****6666',
          ),
        );

        await tester.pumpWidget(
          ProviderScope(
            child: CupertinoApp(
              theme: QingMeiCupertinoTheme.build(UiThemeMode.dark),
              home: CupertinoPageScaffold(
                child: Column(
                  children: [
                    CupertinoLessonPlayerWidget(
                      playInfo: cupertinoLesson,
                      controller: ctrl,
                      onPositionChanged: positions.add,
                      onInsertTimestamp: () => timestampInserted += 1,
                    ),
                    const CupertinoTextField(
                      placeholder: '课堂笔记输入框',
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(Material), findsNothing);
        expect(find.text('00:45 / 10:00'), findsOneWidget);
        expect(find.text('用户136****6666'), findsOneWidget);
        expect(find.byKey(const ValueKey<String>('lesson_watermark_self')), findsOneWidget);
        expect(find.byKey(const ValueKey<String>('lesson_watermark_third')), findsNothing);

        // Toolbar buttons: +15s, -15s, onInsertTimestamp, pure-audio toggle
        await tester.tap(find.text('+15s'));
        await tester.pumpAndSettle();
        expect(find.text('01:00 / 10:00'), findsOneWidget);
        expect(positions.last, 60);

        await tester.tap(find.text('-15s'));
        await tester.pumpAndSettle();
        expect(find.text('00:45 / 10:00'), findsOneWidget);

        await tester.tap(find.text('记时间戳'));
        await tester.pumpAndSettle();
        expect(timestampInserted, 1);

        await tester.tap(find.text('纯音频'));
        await tester.pumpAndSettle();
        expect(find.text('视频模式'), findsOneWidget);

        // Focused EditableText must NOT have its Space/Arrow keys hijacked by player shortcuts
        await tester.tap(find.byType(CupertinoTextField));
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump();
        expect(ctrl.currentPositionSecs, 45);

        // Compact mode & unplayable LessonPlayInfo error state in pure CupertinoApp
        await tester.pumpWidget(
          ProviderScope(
            child: CupertinoApp(
              theme: QingMeiCupertinoTheme.build(UiThemeMode.light),
              home: const CupertinoPageScaffold(
                child: CupertinoLessonPlayerWidget(
                  playInfo: LessonPlayInfo(
                    lessonId: 'L-cup-unplayable',
                    title: '无源课时',
                  ),
                  compact: true,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('暂无可播放的视频源'), findsOneWidget);
        expect(find.text('重试'), findsOneWidget);
        expect(find.text('记时间戳'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
