import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:open_filex/open_filex.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/controllers/controllers.dart';
import '../../../core/ffi/qingmei_api.dart';
import '../../../core/models/models.dart';
import '../../../core/state/app_providers.dart';
import '../../../core/theme/cupertino_theme.dart';
import '../../../core/theme/qingmei_theme.dart' show QingMeiBreakpoints;
import '../../../core/utils/formatters.dart';
import '../../../core/player/player.dart'
    show QingMeiLessonPlayerController;
import '../../widgets/cupertino_lesson_player.dart';
import '../../widgets/cupertino_rich_content.dart';
import '../../widgets/cupertino_state_views.dart';
import '../../widgets/cupertino_toast.dart';

/// Pure Apple HIG Lesson Player page with compliant playback, 60s heartbeat reporting,
/// catalog switching, live room entry, AI summary/timestamps, PDF wares,
/// after-class exercises, timestamped notes, and study duration leaderboard.
class CupertinoLessonPlayerPage extends ConsumerStatefulWidget {
  const CupertinoLessonPlayerPage({
    super.key,
    required this.packageId,
    required this.lessonId,
    this.courseId,
    this.specId,
    this.lessonTitle,
    this.isSubVideo = false,
    this.isLive = false,
    this.initialPositionSecs,
  });

  final String packageId;
  final String lessonId;
  final String? courseId;
  final String? specId;
  final String? lessonTitle;
  final bool isSubVideo;
  final bool isLive;
  final int? initialPositionSecs;

  @override
  ConsumerState<CupertinoLessonPlayerPage> createState() =>
      _CupertinoLessonPlayerPageState();
}

class _CupertinoLessonPlayerPageState
    extends ConsumerState<CupertinoLessonPlayerPage> {
  final _playerWidgetKey = GlobalKey();
  final _playerController = QingMeiLessonPlayerController();
  final _noteCtrl = TextEditingController();
  final _positionSecsNotifier = ValueNotifier<int>(0);
  final _lessonGuard = RequestGenerationGuard();
  final _rankGuard = RequestGenerationGuard();

  int _activeTab = 0; // 0: 目录, 1: AI 总结, 2: 讲义, 3: 练习, 4: 笔记, 5: 时长榜

  late String _activeLessonId;
  String? _activeLessonTitle;
  late bool _activeIsSubVideo;
  late bool _activeIsLive;
  String? _resolvedSpecId;
  String? _resolvedCourseId;

  bool _loading = true;
  Object? _error;
  LessonPlayInfo? _playInfo;
  List<CourseChapterNode> _chapters = const [];
  AiVideoSummary? _aiSummary;
  List<LessonWareItem> _wares = const [];
  List<AfterClassExerciseItem> _exercises = const [];
  CourseDurationRankBoard? _rankBoard;
  RankPeriod _rankPeriod = RankPeriod.daily;
  final Set<String> _downloadingWareIds = <String>{};
  bool _savingNote = false;
  late final QingMeiApi _api;

  String get _effectiveCourseId =>
      (_resolvedCourseId != null && _resolvedCourseId!.isNotEmpty)
          ? _resolvedCourseId!
          : ((widget.courseId != null && widget.courseId!.isNotEmpty)
              ? widget.courseId!
              : widget.packageId);

  String? get _effectiveSpecId =>
      (_resolvedSpecId != null && _resolvedSpecId!.isNotEmpty)
          ? _resolvedSpecId
          : (widget.specId != null && widget.specId!.isNotEmpty
              ? widget.specId
              : null);

  @override
  void initState() {
    super.initState();
    _api = ref.read(qingMeiApiProvider);
    _activeLessonId = widget.lessonId;
    _activeLessonTitle = widget.lessonTitle;
    _activeIsSubVideo = widget.isSubVideo;
    _activeIsLive = widget.isLive;
    _resolvedSpecId = widget.specId;
    _resolvedCourseId = widget.courseId;
    Future.microtask(() {
      _loadCatalog();
      _loadLesson(
        _activeLessonId,
        isSubVideo: _activeIsSubVideo,
        isLive: _activeIsLive,
        overrideStartPosSecs: widget.initialPositionSecs,
      );
    });
  }

  @override
  void dispose() {
    _lessonGuard.invalidate();
    _rankGuard.invalidate();
    _noteCtrl.dispose();
    _positionSecsNotifier.dispose();
    super.dispose();
  }

  CourseLessonNode? _findLessonInCatalog(
    List<CourseChapterNode> nodes,
    String lessonId,
  ) {
    for (final ch in nodes) {
      for (final lesson in ch.lessons) {
        if (lesson.lessonId == lessonId) return lesson;
      }
      final nested = _findLessonInCatalog(ch.children, lessonId);
      if (nested != null) return nested;
    }
    return null;
  }

  Future<void> _loadCatalog() async {
    try {
      final api = ref.read(qingMeiApiProvider);
      final detail = await api.coursePackageDetail(
        widget.packageId,
        skuId: _effectiveSpecId,
      );
      final nextSpec = (detail.skuId != null && detail.skuId!.isNotEmpty)
          ? detail.skuId
          : _resolvedSpecId;
      final nextCourseId =
          detail.courseId.isNotEmpty ? detail.courseId : _resolvedCourseId;
      var chapters = detail.chapters;
      if (chapters.isEmpty) {
        chapters = await api.courseMainVideos(
          widget.packageId,
          skuId: nextSpec,
        );
      }
      if (!mounted) return;
      setState(() {
        _chapters = chapters;
        _resolvedSpecId = nextSpec;
        _resolvedCourseId = nextCourseId;
      });
    } catch (_) {}
  }

  Future<void> _loadLesson(
    String lessonId, {
    bool isSubVideo = false,
    bool isLive = false,
    String? titleHint,
    int? overrideStartPosSecs,
  }) async {
    final token = _lessonGuard.next();
    final catalogLesson = _findLessonInCatalog(_chapters, lessonId);
    final effectiveLive = isLive || (catalogLesson?.isLive ?? false);
    var effectiveSubVideo = isSubVideo || (catalogLesson?.isSubVideo ?? false);

    setState(() {
      _activeLessonId = lessonId;
      if (titleHint != null && titleHint.isNotEmpty) {
        _activeLessonTitle = titleHint;
      }
      _activeIsSubVideo = effectiveSubVideo;
      _activeIsLive = effectiveLive;
      _loading = true;
      _error = null;
      _aiSummary = null;
      _wares = const [];
      _exercises = const [];
    });

    final api = ref.read(qingMeiApiProvider);
    try {
      final rawInfo = await api.courseLessonPlayInfo(
        lessonId,
        productId: _effectiveCourseId,
        skuId: _effectiveSpecId,
        isSubVideo: effectiveSubVideo,
      );
      if (!mounted || !_lessonGuard.isCurrent(token)) return;
      final startSecs =
          (overrideStartPosSecs != null && overrideStartPosSecs > 0)
              ? overrideStartPosSecs
              : rawInfo.lastPlayPosition;
      final playInfo =
          (overrideStartPosSecs != null && overrideStartPosSecs > 0)
              ? LessonPlayInfo(
                  lessonId: rawInfo.lessonId,
                  title: rawInfo.title,
                  appId: rawInfo.appId,
                  fileId: rawInfo.fileId,
                  videoSign: rawInfo.videoSign,
                  psign: rawInfo.psign,
                  audioPsign: rawInfo.audioPsign,
                  licenseUrl: rawInfo.licenseUrl,
                  playUrl: rawInfo.playUrl,
                  audioUrl: rawInfo.audioUrl,
                  waterMarkDto: rawInfo.waterMarkDto,
                  lastPlayPosition: startSecs,
                  durationSecs: rawInfo.durationSecs,
                  hasBuy: rawInfo.hasBuy,
                  audition: rawInfo.audition,
                  saleModel: rawInfo.saleModel,
                  supportsAudioOnly: rawInfo.supportsAudioOnly,
                  videoMark: rawInfo.videoMark,
                )
              : rawInfo;
      effectiveSubVideo = effectiveSubVideo || playInfo.videoMark == 1;
      _positionSecsNotifier.value = startSecs;
      _playerController.currentPositionSecs = startSecs;
      setState(() {
        _playInfo = playInfo;
        if (playInfo.title.isNotEmpty) _activeLessonTitle = playInfo.title;
        _activeIsSubVideo = effectiveSubVideo;
        _loading = false;
      });
      await _loadSidePanels(
        playInfo,
        token: token,
        lessonId: lessonId,
        isSubVideo: effectiveSubVideo,
      );
    } catch (e) {
      if (!mounted || !_lessonGuard.isCurrent(token)) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  Future<void> _loadSidePanels(
    LessonPlayInfo info, {
    required int token,
    required String lessonId,
    required bool isSubVideo,
  }) async {
    final api = ref.read(qingMeiApiProvider);
    Future<void> safe(Future<void> Function() fn) async {
      try {
        await fn();
      } catch (_) {}
    }

    await Future.wait([
      if (info.fileId?.isNotEmpty == true)
        safe(() async {
          final ai = await api.courseAiSummary(info.fileId!);
          if (mounted &&
              _lessonGuard.isCurrent(token) &&
              _activeLessonId == lessonId) {
            setState(() => _aiSummary = ai);
          }
        }),
      safe(() async {
        final wares = await api.courseLessonWares(
          lessonId,
          productId: _effectiveCourseId,
          skuId: _effectiveSpecId,
        );
        if (mounted &&
            _lessonGuard.isCurrent(token) &&
            _activeLessonId == lessonId) {
          setState(() => _wares = wares);
        }
      }),
      safe(() async {
        final ex = await api.courseAfterClassExercises(
          lessonId,
          productId: _effectiveCourseId,
          videoId: info.fileId,
          isSubVideo: isSubVideo,
        );
        if (mounted &&
            _lessonGuard.isCurrent(token) &&
            _activeLessonId == lessonId) {
          setState(() => _exercises = ex);
        }
      }),
      safe(() async {
        final note = await api.courseGetNote(
          _effectiveCourseId,
          lessonId,
          specId: _effectiveSpecId,
        );
        if (mounted &&
            _lessonGuard.isCurrent(token) &&
            _activeLessonId == lessonId) {
          _noteCtrl.text = note?.content ?? '';
        }
      }),
      safe(() async {
        final rankToken = _rankGuard.next();
        final rank = await api.coursePlayRank(
          _effectiveCourseId,
          specId: _effectiveSpecId,
          period: _rankPeriod,
        );
        if (mounted && _rankGuard.isCurrent(rankToken)) {
          setState(() => _rankBoard = rank);
        }
      }),
    ]);
  }

  void _handlePlaybackHeartbeat({
    required int positionSecs,
    required int durationSecs,
    required double playbackRate,
    required bool isPaused,
    required bool isEnded,
    required int viewTimeMs,
  }) {
    final info = _playInfo;
    if (info == null) return;
    unawaited(
      _api
          .courseReportHeartbeat(
            LessonHeartbeatRequest(
              lessonId: _activeLessonId,
              productId: _effectiveCourseId,
              skuId: _effectiveSpecId,
              playPosSecs: positionSecs.toDouble(),
              durationSecs:
                  (durationSecs > 0 ? durationSecs : info.durationSecs)
                      .toDouble(),
              playbackRate: playbackRate,
              isPaused: isPaused,
              isEnded: isEnded,
              isLive: _activeIsLive,
              whetherAudition: info.audition,
              viewTimeMs: viewTimeMs,
            ),
          )
          .catchError((_) {}),
    );
  }

  Future<void> _openLiveRoom() async {
    final serial = (_playInfo?.fileId?.isNotEmpty ?? false)
        ? _playInfo!.fileId!
        : _activeLessonId;
    try {
      final entry = await ref.read(qingMeiApiProvider).courseLiveEntry(
            serial,
            _effectiveCourseId,
            skuId: _effectiveSpecId,
          );
      if (!mounted) return;
      if (entry.entryUrl.isNotEmpty) {
        final uri = Uri.tryParse(entry.entryUrl);
        if (uri != null &&
            await launchUrl(uri, mode: LaunchMode.externalApplication)) {
          return;
        }
      }
      if (!mounted) return;
      showCupertinoToast(context, '暂未获取到直播间入口，请稍后再试', isError: true);
    } catch (e) {
      if (mounted) {
        showCupertinoToast(context, '获取直播间入口失败：$e', isError: true);
      }
    }
  }

  void _insertTimestampIntoNote() {
    final secs = _positionSecsNotifier.value;
    final stamp = '[${formatDurationSecs(secs)}] ';
    final current = _noteCtrl.text;
    final sel = _noteCtrl.selection;
    if (sel.isValid && sel.start >= 0 && sel.end <= current.length) {
      final next = current.replaceRange(sel.start, sel.end, stamp);
      _noteCtrl.value = TextEditingValue(
        text: next,
        selection: TextSelection.collapsed(offset: sel.start + stamp.length),
      );
    } else {
      final next = current.isEmpty ? stamp : '$current\n$stamp';
      _noteCtrl.value = TextEditingValue(
        text: next,
        selection: TextSelection.collapsed(offset: next.length),
      );
    }
  }

  Future<void> _downloadAndOpenWare(LessonWareItem ware) async {
    setState(() => _downloadingWareIds.add(ware.id));
    try {
      final cached =
          await ref.read(qingMeiApiProvider).courseCacheWarePdf(ware);
      if (!mounted) return;
      setState(() => _downloadingWareIds.remove(ware.id));
      if (cached.localCachedPath?.isNotEmpty == true) {
        await OpenFilex.open(cached.localCachedPath!);
        if (mounted) showCupertinoToast(context, '已缓存并打开讲义');
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _downloadingWareIds.remove(ware.id));
      showCupertinoToast(context, '下载讲义失败：$e', isError: true);
    }
  }

  Future<void> _saveNote() async {
    final text = _noteCtrl.text.trim();
    if (text.isEmpty) {
      showCupertinoToast(context, '请输入笔记内容', isError: true);
      return;
    }
    setState(() => _savingNote = true);
    try {
      await ref.read(qingMeiApiProvider).courseSaveNote(
            SaveCourseNoteRequest(
              courseId: _effectiveCourseId,
              specId: _effectiveSpecId,
              lessonId: _activeLessonId,
              videoPositionSecs: _positionSecsNotifier.value,
              content: text,
            ),
          );
      if (!mounted) return;
      setState(() => _savingNote = false);
      showCupertinoToast(context, '随堂笔记已保存');
    } catch (e) {
      if (!mounted) return;
      setState(() => _savingNote = false);
      showCupertinoToast(context, '保存失败：$e', isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.qmCupertino;
    final isPlayerFullscreen = ref.watch(playerFullscreenProvider);
    final width = MediaQuery.sizeOf(context).width;
    final isPhone = QingMeiBreakpoints.isPhone(width);
    final isWide = QingMeiBreakpoints.supportsMasterDetail(width);
    final padH = isPhone ? 16.0 : 28.0;
    final title = _playInfo?.title.isNotEmpty == true
        ? _playInfo!.title
        : (_activeLessonTitle ?? '课时播放');

    if (_loading) return const CupertinoLoadingView(message: '加载课时与播放信息...');
    if (_error != null) {
      return CupertinoErrorView(
        error: _error!,
        onRetry: () => _loadLesson(
          _activeLessonId,
          isSubVideo: _activeIsSubVideo,
          isLive: _activeIsLive,
        ),
      );
    }

    final playerWidget = _playInfo != null
        ? CupertinoLessonPlayerWidget(
            key: _playerWidgetKey,
            playInfo: _playInfo!,
            controller: _playerController,
            onPositionChanged: (secs) {
              if (_positionSecsNotifier.value != secs) {
                _positionSecsNotifier.value = secs;
              }
            },
            onHeartbeat: _handlePlaybackHeartbeat,
          )
        : null;

    if (isPlayerFullscreen && playerWidget != null) {
      return SizedBox.expand(child: playerWidget);
    }

    final playerArea = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!isPhone) ...[
          Row(
            children: [
              CupertinoButton(
                padding: EdgeInsets.zero,
                minimumSize: Size.zero,
                onPressed: () {
                  if (context.canPop()) {
                    context.pop();
                  } else {
                    context.go('/courses');
                  }
                },
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(CupertinoIcons.chevron_left,
                        size: 18, color: p.accent),
                    const Text('返回课程', style: TextStyle(fontSize: 14)),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                    color: p.label,
                    decoration: TextDecoration.none,
                  ),
                ),
              ),
              if (_activeIsLive)
                CupertinoButton.tinted(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  minimumSize: Size.zero,
                  onPressed: _openLiveRoom,
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(CupertinoIcons.dot_radiowaves_left_right, size: 14),
                      SizedBox(width: 4),
                      Text('进入直播间', style: TextStyle(fontSize: 12.5)),
                    ],
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
        ] else if (_activeIsLive) ...[
          Align(
            alignment: Alignment.centerRight,
            child: CupertinoButton.tinted(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              minimumSize: Size.zero,
              onPressed: _openLiveRoom,
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(CupertinoIcons.dot_radiowaves_left_right, size: 14),
                  SizedBox(width: 4),
                  Text('进入直播间', style: TextStyle(fontSize: 12.5)),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
        ],
        ?playerWidget,
      ],
    );

    final companionPanel = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: CupertinoSlidingSegmentedControl<int>(
            groupValue: _activeTab,
            children: const {
              0: Padding(
                padding: EdgeInsets.symmetric(horizontal: 6, vertical: 5),
                child: Text('目录', style: TextStyle(fontSize: 12)),
              ),
              1: Padding(
                padding: EdgeInsets.symmetric(horizontal: 6, vertical: 5),
                child: Text('AI 总结', style: TextStyle(fontSize: 12)),
              ),
              2: Padding(
                padding: EdgeInsets.symmetric(horizontal: 6, vertical: 5),
                child: Text('讲义', style: TextStyle(fontSize: 12)),
              ),
              3: Padding(
                padding: EdgeInsets.symmetric(horizontal: 6, vertical: 5),
                child: Text('练习', style: TextStyle(fontSize: 12)),
              ),
              4: Padding(
                padding: EdgeInsets.symmetric(horizontal: 6, vertical: 5),
                child: Text('笔记', style: TextStyle(fontSize: 12)),
              ),
              5: Padding(
                padding: EdgeInsets.symmetric(horizontal: 6, vertical: 5),
                child: Text('时长榜', style: TextStyle(fontSize: 12)),
              ),
            },
            onValueChanged: (v) {
              if (v == null) return;
              HapticFeedback.selectionClick();
              setState(() => _activeTab = v);
            },
          ),
        ),
        const SizedBox(height: 12),
        _buildActiveTabBody(p),
      ],
    );

    if (isWide) {
      return Padding(
        padding: EdgeInsets.fromLTRB(padH, 16, padH, 20),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(flex: 6, child: SingleChildScrollView(child: playerArea)),
            const SizedBox(width: 18),
            Expanded(
              flex: 4,
              child: SingleChildScrollView(child: companionPanel),
            ),
          ],
        ),
      );
    }

    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(padH, 12, padH, 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          playerArea,
          const SizedBox(height: 16),
          companionPanel,
        ],
      ),
    );
  }

  Widget _buildActiveTabBody(QingMeiCupertinoPalette p) {
    switch (_activeTab) {
      case 0:
        return _buildCatalogTab(p);
      case 1:
        return _buildAiSummaryTab(p);
      case 2:
        return _buildWaresTab(p);
      case 3:
        return _buildExercisesTab(p);
      case 4:
        return _buildNoteTab(p);
      default:
        return _buildRankTab(p);
    }
  }

  List<CourseLessonNode> _flattenLessons(List<CourseChapterNode> nodes) {
    final result = <CourseLessonNode>[];
    for (final ch in nodes) {
      result.addAll(ch.lessons);
      if (ch.children.isNotEmpty) {
        result.addAll(_flattenLessons(ch.children));
      }
    }
    return result;
  }

  Widget _buildCatalogTab(QingMeiCupertinoPalette p) {
    final lessons = _flattenLessons(_chapters);
    if (lessons.isEmpty) {
      return const CupertinoEmptyView(
        icon: CupertinoIcons.list_bullet,
        title: '暂无课程目录',
      );
    }
    return CupertinoListSection.insetGrouped(
      margin: EdgeInsets.zero,
      backgroundColor: CupertinoColors.transparent,
      children: [
        for (final lesson in lessons)
          CupertinoListTile.notched(
            backgroundColor:
                lesson.lessonId == _activeLessonId ? p.accentTint : p.cardBg,
            leading: Icon(
              lesson.lessonId == _activeLessonId
                  ? CupertinoIcons.play_circle_fill
                  : CupertinoIcons.play_circle,
              color: lesson.lessonId == _activeLessonId
                  ? p.accent
                  : p.secondaryLabel,
            ),
            title: Text(
              lesson.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 14,
                fontWeight: lesson.lessonId == _activeLessonId
                    ? FontWeight.w600
                    : FontWeight.w400,
              ),
            ),
            subtitle: lesson.durationSecs > 0
                ? Text(formatDurationSecs(lesson.durationSecs))
                : null,
            trailing: lesson.isLive
                ? CupertinoPillBadge(label: '直播', color: p.destructive)
                : null,
            onTap: lesson.lessonId == _activeLessonId
                ? null
                : () => _loadLesson(
                      lesson.lessonId,
                      isSubVideo: lesson.isSubVideo,
                      isLive: lesson.isLive,
                      titleHint: lesson.title,
                    ),
          ),
      ],
    );
  }

  Widget _buildAiSummaryTab(QingMeiCupertinoPalette p) {
    final ai = _aiSummary;
    if (ai == null ||
        (ai.summaryText == null &&
            ai.outlineHtml == null &&
            ai.knowledgeNodes.isEmpty)) {
      return const CupertinoEmptyView(
        icon: CupertinoIcons.sparkles,
        title: '暂无 AI 课程总结',
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (ai.summaryText?.isNotEmpty == true) ...[
          CupertinoGroupedCard(
            padding: const EdgeInsets.all(14),
            child: Text(
              ai.summaryText!,
              style: TextStyle(
                fontSize: 14,
                height: 1.6,
                color: p.label,
                decoration: TextDecoration.none,
              ),
            ),
          ),
          const SizedBox(height: 12),
        ],
        if (ai.knowledgeNodes.isNotEmpty)
          CupertinoListSection.insetGrouped(
            margin: EdgeInsets.zero,
            backgroundColor: CupertinoColors.transparent,
            children: [
              for (final node in ai.knowledgeNodes)
                CupertinoListTile.notched(
                  leading: CupertinoPillBadge(
                    label: formatDurationSecs(node.startSecs),
                    color: p.accent,
                  ),
                  title: Text(node.title, style: const TextStyle(fontSize: 14)),
                  subtitle: node.summary?.isNotEmpty == true
                      ? Text(node.summary!, maxLines: 2)
                      : null,
                  onTap: () => _playerController.seekTo(node.startSecs),
                ),
            ],
          ),
        if (ai.outlineHtml?.isNotEmpty == true) ...[
          const SizedBox(height: 12),
          CupertinoGroupedCard(
            padding: const EdgeInsets.all(14),
            child: CupertinoRichHtmlView(html: ai.outlineHtml!, fontSize: 14),
          ),
        ],
      ],
    );
  }

  Widget _buildWaresTab(QingMeiCupertinoPalette p) {
    if (_wares.isEmpty) {
      return const CupertinoEmptyView(
        icon: CupertinoIcons.doc_richtext,
        title: '本讲暂无配套讲义',
      );
    }
    return CupertinoListSection.insetGrouped(
      margin: EdgeInsets.zero,
      backgroundColor: CupertinoColors.transparent,
      children: [
        for (final w in _wares)
          CupertinoListTile.notched(
            leading: Icon(CupertinoIcons.doc_richtext, color: p.warning),
            title: Text(w.title, style: const TextStyle(fontSize: 14)),
            subtitle: w.fileSizeBytes != null
                ? Text(formatBytes(w.fileSizeBytes!))
                : null,
            trailing: _downloadingWareIds.contains(w.id)
                ? const CupertinoActivityIndicator()
                : Icon(CupertinoIcons.cloud_download, color: p.accent),
            onTap: _downloadingWareIds.contains(w.id)
                ? null
                : () => _downloadAndOpenWare(w),
          ),
      ],
    );
  }

  Widget _buildExercisesTab(QingMeiCupertinoPalette p) {
    if (_exercises.isEmpty) {
      return const CupertinoEmptyView(
        icon: CupertinoIcons.doc_text,
        title: '本讲暂无课后练习',
      );
    }
    return CupertinoListSection.insetGrouped(
      margin: EdgeInsets.zero,
      backgroundColor: CupertinoColors.transparent,
      children: [
        for (final ex in _exercises)
          CupertinoListTile.notched(
            leading: Icon(CupertinoIcons.pencil_circle_fill, color: p.accent),
            title: Text(ex.title, style: const TextStyle(fontSize: 14)),
            subtitle: Text('${ex.doneCount}/${ex.questionCount} 题'),
            trailing: const CupertinoListTileChevron(),
            onTap: () => context.push(
              '/exercise/${Uri.encodeComponent(ex.paperId)}?title=${Uri.encodeComponent(ex.title)}',
            ),
          ),
      ],
    );
  }

  Widget _buildNoteTab(QingMeiCupertinoPalette p) {
    return CupertinoGroupedCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              ValueListenableBuilder<int>(
                valueListenable: _positionSecsNotifier,
                builder: (context, secs, _) => CupertinoButton.tinted(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  minimumSize: Size.zero,
                  onPressed: _insertTimestampIntoNote,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(CupertinoIcons.clock, size: 13),
                      const SizedBox(width: 4),
                      Text(
                        '记时间戳 ${formatDurationSecs(secs)}',
                        style: const TextStyle(
                          fontSize: 12,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          CupertinoTextField(
            controller: _noteCtrl,
            minLines: 6,
            maxLines: 12,
            placeholder: '记下本讲老师强调的高频考点与口诀...',
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: p.groupedBg,
              borderRadius: BorderRadius.circular(10),
            ),
          ),
          const SizedBox(height: 12),
          CupertinoButton.filled(
            padding: const EdgeInsets.symmetric(vertical: 11),
            onPressed: _savingNote ? null : _saveNote,
            child: _savingNote
                ? const CupertinoActivityIndicator(color: CupertinoColors.white)
                : const Text(
                    '保存随堂笔记',
                    style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildRankTab(QingMeiCupertinoPalette p) {
    final entries = _rankBoard?.entries ?? const [];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CupertinoSlidingSegmentedControl<RankPeriod>(
          groupValue: _rankPeriod,
          children: const {
            RankPeriod.daily: Text('日榜', style: TextStyle(fontSize: 12.5)),
            RankPeriod.weekly: Text('周榜', style: TextStyle(fontSize: 12.5)),
            RankPeriod.monthly: Text('月榜', style: TextStyle(fontSize: 12.5)),
            RankPeriod.total: Text('总榜', style: TextStyle(fontSize: 12.5)),
          },
          onValueChanged: (period) async {
            if (period == null || period == _rankPeriod) return;
            setState(() => _rankPeriod = period);
            final token = _rankGuard.next();
            try {
              final board = await ref.read(qingMeiApiProvider).coursePlayRank(
                    _effectiveCourseId,
                    specId: _effectiveSpecId,
                    period: period,
                  );
              if (mounted && _rankGuard.isCurrent(token)) {
                setState(() => _rankBoard = board);
              }
            } catch (_) {}
          },
        ),
        const SizedBox(height: 12),
        if (entries.isEmpty)
          const CupertinoEmptyView(
            icon: CupertinoIcons.chart_bar,
            title: '暂无学习时长排行',
          )
        else
          CupertinoListSection.insetGrouped(
            margin: EdgeInsets.zero,
            backgroundColor: CupertinoColors.transparent,
            children: [
              for (final e in entries)
                CupertinoListTile.notched(
                  backgroundColor: e.isMe ? p.accentTint : p.cardBg,
                  leading: Text(
                    '#${e.rank}',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: e.rank <= 3 ? p.warning : p.secondaryLabel,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  title: Text(e.nickname, style: const TextStyle(fontSize: 14)),
                  additionalInfo: Text(formatDurationSecs(e.durationSecs)),
                ),
            ],
          ),
      ],
    );
  }
}
