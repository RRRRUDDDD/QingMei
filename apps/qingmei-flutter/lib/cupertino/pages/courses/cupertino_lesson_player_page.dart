import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:open_filex/open_filex.dart';

import '../../../core/models/models.dart';
import '../../../core/state/app_providers.dart';
import '../../../core/theme/cupertino_theme.dart';
import '../../../core/theme/qingmei_theme.dart' show QingMeiBreakpoints;
import '../../../core/utils/formatters.dart';
import '../../../widgets/lesson_player_widget.dart'
    show QingMeiLessonPlayerController;
import '../../widgets/cupertino_lesson_player.dart';
import '../../widgets/cupertino_rich_content.dart';
import '../../widgets/cupertino_state_views.dart';
import '../../widgets/cupertino_toast.dart';

/// Pure Apple HIG Lesson Player page with compliant playback, AI summary/timestamps,
/// PDF wares, after-class exercises, notes, and study duration leaderboard.
class CupertinoLessonPlayerPage extends ConsumerStatefulWidget {
  const CupertinoLessonPlayerPage({
    super.key,
    required this.packageId,
    required this.lessonId,
    this.courseId,
    this.specId,
    this.lessonTitle,
  });

  final String packageId;
  final String lessonId;
  final String? courseId;
  final String? specId;
  final String? lessonTitle;

  @override
  ConsumerState<CupertinoLessonPlayerPage> createState() =>
      _CupertinoLessonPlayerPageState();
}

class _CupertinoLessonPlayerPageState
    extends ConsumerState<CupertinoLessonPlayerPage> {
  final _playerController = QingMeiLessonPlayerController();
  final _noteCtrl = TextEditingController();
  int _activeTab = 0; // 0: AI 总结, 1: 讲义, 2: 课后练, 3: 笔记, 4: 时长榜

  bool _loading = true;
  Object? _error;
  LessonPlayInfo? _playInfo;
  AiVideoSummary? _aiSummary;
  List<LessonWareItem> _wares = const [];
  List<AfterClassExerciseItem> _exercises = const [];
  CourseDurationRankBoard? _rankBoard;
  RankPeriod _rankPeriod = RankPeriod.daily;
  final Set<String> _downloadingWareIds = <String>{};
  bool _savingNote = false;

  String get _effectiveCourseId =>
      widget.courseId?.isNotEmpty == true ? widget.courseId! : widget.packageId;

  @override
  void initState() {
    super.initState();
    Future.microtask(_loadAll);
  }

  @override
  void dispose() {
    _noteCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadAll() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final api = ref.read(qingMeiApiProvider);
    try {
      final playInfo = await api.courseLessonPlayInfo(
        widget.lessonId,
        productId: widget.packageId,
        skuId: widget.specId,
      );
      if (!mounted) return;
      setState(() {
        _playInfo = playInfo;
        _loading = false;
      });
      await _loadSidePanels(playInfo);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  Future<void> _loadSidePanels(LessonPlayInfo info) async {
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
          if (mounted) setState(() => _aiSummary = ai);
        }),
      safe(() async {
        final wares = await api.courseLessonWares(
          widget.lessonId,
          productId: widget.packageId,
          skuId: widget.specId,
        );
        if (mounted) setState(() => _wares = wares);
      }),
      safe(() async {
        final ex = await api.courseAfterClassExercises(
          widget.lessonId,
          productId: widget.packageId,
          videoId: info.fileId,
        );
        if (mounted) setState(() => _exercises = ex);
      }),
      safe(() async {
        final note = await api.courseGetNote(
          _effectiveCourseId,
          widget.lessonId,
          specId: widget.specId,
        );
        if (mounted && note != null) {
          _noteCtrl.text = note.content;
        }
      }),
      safe(() async {
        final rank = await api.coursePlayRank(
          _effectiveCourseId,
          specId: widget.specId,
          period: _rankPeriod,
        );
        if (mounted) setState(() => _rankBoard = rank);
      }),
    ]);
  }

  Future<void> _downloadAndOpenWare(LessonWareItem ware) async {
    setState(() => _downloadingWareIds.add(ware.id));
    try {
      final cached = await ref.read(qingMeiApiProvider).courseCacheWarePdf(ware);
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
              specId: widget.specId,
              lessonId: widget.lessonId,
              videoPositionSecs: _playerController.currentPositionSecs,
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
    final width = MediaQuery.sizeOf(context).width;
    final isPhone = QingMeiBreakpoints.isPhone(width);
    final isWide = QingMeiBreakpoints.supportsMasterDetail(width);
    final padH = isPhone ? 16.0 : 28.0;
    final title = _playInfo?.title.isNotEmpty == true
        ? _playInfo!.title
        : (widget.lessonTitle ?? '课时播放');

    if (_loading) return const CupertinoLoadingView(message: '加载课时与播放信息...');
    if (_error != null) {
      return CupertinoErrorView(error: _error!, onRetry: _loadAll);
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
            ],
          ),
          const SizedBox(height: 12),
        ],
        if (_playInfo != null)
          CupertinoLessonPlayerWidget(
            playInfo: _playInfo!,
            controller: _playerController,
          ),
      ],
    );

    final companionPanel = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CupertinoSlidingSegmentedControl<int>(
          groupValue: _activeTab,
          children: const {
            0: Padding(
              padding: EdgeInsets.symmetric(vertical: 5),
              child: Text('AI 总结', style: TextStyle(fontSize: 12)),
            ),
            1: Padding(
              padding: EdgeInsets.symmetric(vertical: 5),
              child: Text('讲义', style: TextStyle(fontSize: 12)),
            ),
            2: Padding(
              padding: EdgeInsets.symmetric(vertical: 5),
              child: Text('练习', style: TextStyle(fontSize: 12)),
            ),
            3: Padding(
              padding: EdgeInsets.symmetric(vertical: 5),
              child: Text('笔记', style: TextStyle(fontSize: 12)),
            ),
            4: Padding(
              padding: EdgeInsets.symmetric(vertical: 5),
              child: Text('时长榜', style: TextStyle(fontSize: 12)),
            ),
          },
          onValueChanged: (v) {
            if (v == null) return;
            HapticFeedback.selectionClick();
            setState(() => _activeTab = v);
          },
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
        return _buildAiSummaryTab(p);
      case 1:
        return _buildWaresTab(p);
      case 2:
        return _buildExercisesTab(p);
      case 3:
        return _buildNoteTab(p);
      default:
        return _buildRankTab(p);
    }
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
            try {
              final board = await ref.read(qingMeiApiProvider).coursePlayRank(
                    _effectiveCourseId,
                    specId: widget.specId,
                    period: period,
                  );
              if (mounted) setState(() => _rankBoard = board);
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
