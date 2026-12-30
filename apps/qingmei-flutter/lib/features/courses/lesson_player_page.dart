import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:open_filex/open_filex.dart';

import '../../core/models/models.dart';
import '../../core/state/app_providers.dart';
import '../../core/theme/qingmei_theme.dart';
import '../../core/utils/formatters.dart';
import '../../widgets/lesson_player_widget.dart';
import '../../widgets/rich_content.dart';
import '../../widgets/state_views.dart';

/// NotebookLM Studio dual-cabin lesson player page:
/// - Wide (`>= 840dp`): Left 62% player + header + after-class exercises; Right 38% 5-tab study panel.
/// - Phone (`< 840dp`): Clean vertically stacked layout with full 5-tab study panel.
class LessonPlayerPage extends ConsumerStatefulWidget {
  const LessonPlayerPage({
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
  ConsumerState<LessonPlayerPage> createState() => _LessonPlayerPageState();
}

class _LessonPlayerPageState extends ConsumerState<LessonPlayerPage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  final QingMeiLessonPlayerController _playerController =
      QingMeiLessonPlayerController();
  final TextEditingController _noteController = TextEditingController();

  late String _activeLessonId;
  String? _activeLessonTitle;

  LessonPlayInfo? _playInfo;
  bool _loadingPlay = true;
  Object? _playError;

  List<CourseChapterNode> _chapters = const [];
  bool _loadingCatalog = true;

  AiVideoSummary? _aiSummary;
  bool _loadingAi = false;

  CourseNoteItem? _noteItem;
  bool _loadingNote = false;
  bool _savingNote = false;

  List<LessonWareItem> _wares = const [];
  bool _loadingWares = false;
  final Set<String> _downloadingWareIds = <String>{};

  List<AfterClassExerciseItem> _exercises = const [];
  bool _loadingExercises = false;

  RankPeriod _rankPeriod = RankPeriod.daily;
  CourseDurationRankBoard? _rankBoard;
  bool _loadingRank = false;

  int _currentPositionSecs = 0;

  String get _effectiveCourseId =>
      (widget.courseId != null && widget.courseId!.isNotEmpty)
          ? widget.courseId!
          : widget.packageId;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 5, vsync: this);
    _activeLessonId = widget.lessonId;
    _activeLessonTitle = widget.lessonTitle;
    _loadCatalog();
    _loadRank();
    _loadLessonBundle(_activeLessonId);
  }

  @override
  void dispose() {
    _tabController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  Future<void> _loadCatalog() async {
    setState(() => _loadingCatalog = true);
    try {
      final api = ref.read(qingMeiApiProvider);
      final detail = await api.coursePackageDetail(
        widget.packageId,
        skuId: widget.specId,
      );
      var chapters = detail.chapters;
      if (chapters.isEmpty) {
        chapters = await api.courseMainVideos(
          widget.packageId,
          skuId: detail.skuId ?? widget.specId,
        );
      }
      if (!mounted) return;
      setState(() {
        _chapters = chapters;
        _loadingCatalog = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadingCatalog = false);
    }
  }

  Future<void> _loadLessonBundle(String lessonId) async {
    setState(() {
      _activeLessonId = lessonId;
      _loadingPlay = true;
      _playError = null;
      _aiSummary = null;
      _wares = const [];
      _exercises = const [];
    });

    final api = ref.read(qingMeiApiProvider);

    // Load play info first (so fileId is available for AI summary)
    try {
      final info = await api.courseLessonPlayInfo(
        lessonId,
        productId: widget.packageId,
        skuId: widget.specId,
      );
      if (!mounted || _activeLessonId != lessonId) return;
      setState(() {
        _playInfo = info;
        if (info.title.isNotEmpty) _activeLessonTitle = info.title;
        _currentPositionSecs = info.lastPlayPosition;
        _playerController.currentPositionSecs = info.lastPlayPosition;
        _loadingPlay = false;
      });

      if (info.fileId != null && info.fileId!.isNotEmpty) {
        _loadAiSummary(info.fileId!);
      }
    } catch (e) {
      if (!mounted || _activeLessonId != lessonId) return;
      setState(() {
        _playError = e;
        _loadingPlay = false;
      });
    }

    // Load secondary study panels in parallel
    await Future.wait([
      _loadNote(lessonId),
      _loadWares(lessonId),
      _loadExercises(lessonId),
    ]);
  }

  Future<void> _loadAiSummary(String fileId) async {
    setState(() => _loadingAi = true);
    try {
      final summary = await ref.read(qingMeiApiProvider).courseAiSummary(fileId);
      if (!mounted) return;
      setState(() {
        _aiSummary = summary;
        _loadingAi = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadingAi = false);
    }
  }

  Future<void> _loadNote(String lessonId) async {
    setState(() => _loadingNote = true);
    try {
      final note = await ref.read(qingMeiApiProvider).courseGetNote(
            _effectiveCourseId,
            lessonId,
            specId: widget.specId,
          );
      if (!mounted || _activeLessonId != lessonId) return;
      setState(() {
        _noteItem = note;
        _noteController.text = note?.content ?? '';
        _loadingNote = false;
      });
    } catch (_) {
      if (!mounted || _activeLessonId != lessonId) return;
      setState(() => _loadingNote = false);
    }
  }

  Future<void> _saveNote() async {
    final content = _noteController.text.trim();
    if (content.isEmpty) {
      showQingMeiSnackBar(context, '请先输入随堂笔记内容', isError: true);
      return;
    }
    setState(() => _savingNote = true);
    try {
      final saved = await ref.read(qingMeiApiProvider).courseSaveNote(
            SaveCourseNoteRequest(
              noteId: _noteItem?.id,
              courseId: _effectiveCourseId,
              specId: widget.specId,
              lessonId: _activeLessonId,
              videoPositionSecs: _playerController.currentPositionSecs,
              content: content,
            ),
          );
      if (!mounted) return;
      setState(() {
        _noteItem = saved;
        _savingNote = false;
      });
      showQingMeiSnackBar(context, '随堂笔记已保存');
    } catch (e) {
      if (!mounted) return;
      setState(() => _savingNote = false);
      showQingMeiSnackBar(context, '保存笔记失败：$e', isError: true);
    }
  }

  void _insertTimestampToNote() {
    final stamp = '[${formatDurationSecs(_playerController.currentPositionSecs)}] ';
    final text = _noteController.text;
    final sel = _noteController.selection;
    final start = sel.isValid ? sel.start : text.length;
    final end = sel.isValid ? sel.end : text.length;
    final nextText = text.replaceRange(start, end, stamp);
    _noteController.value = TextEditingValue(
      text: nextText,
      selection: TextSelection.collapsed(offset: start + stamp.length),
    );
  }

  Future<void> _loadWares(String lessonId) async {
    setState(() => _loadingWares = true);
    try {
      final list = await ref.read(qingMeiApiProvider).courseLessonWares(lessonId);
      if (!mounted || _activeLessonId != lessonId) return;
      setState(() {
        _wares = list;
        _loadingWares = false;
      });
    } catch (_) {
      if (!mounted || _activeLessonId != lessonId) return;
      setState(() => _loadingWares = false);
    }
  }

  Future<void> _openOrDownloadWare(LessonWareItem ware) async {
    if (_downloadingWareIds.contains(ware.id)) return;
    setState(() => _downloadingWareIds.add(ware.id));
    try {
      String? localPath = ware.localCachedPath;
      if (localPath == null || localPath.isEmpty) {
        final cached = await ref.read(qingMeiApiProvider).courseCacheWarePdf(ware);
        localPath = cached.localCachedPath;
        if (mounted) {
          setState(() {
            _wares = _wares.map((w) => w.id == ware.id ? cached : w).toList();
          });
        }
      }
      if (localPath != null && localPath.isNotEmpty) {
        final res = await OpenFilex.open(localPath);
        if (mounted && res.type != ResultType.done) {
          showQingMeiSnackBar(context, '讲义已缓存，打开状态：${res.message}');
        }
      } else if (mounted) {
        showQingMeiSnackBar(context, '讲义未返回本地路径', isError: true);
      }
    } catch (e) {
      if (mounted) {
        showQingMeiSnackBar(context, '下载或打开讲义失败：$e', isError: true);
      }
    } finally {
      if (mounted) {
        setState(() => _downloadingWareIds.remove(ware.id));
      }
    }
  }

  Future<void> _loadExercises(String lessonId) async {
    setState(() => _loadingExercises = true);
    try {
      final list =
          await ref.read(qingMeiApiProvider).courseAfterClassExercises(lessonId);
      if (!mounted || _activeLessonId != lessonId) return;
      setState(() {
        _exercises = list;
        _loadingExercises = false;
      });
    } catch (_) {
      if (!mounted || _activeLessonId != lessonId) return;
      setState(() => _loadingExercises = false);
    }
  }

  Future<void> _loadRank() async {
    setState(() => _loadingRank = true);
    try {
      final board = await ref.read(qingMeiApiProvider).coursePlayRank(
            _effectiveCourseId,
            specId: widget.specId,
            period: _rankPeriod,
          );
      if (!mounted) return;
      setState(() {
        _rankBoard = board;
        _loadingRank = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadingRank = false);
    }
  }

  void _goBack() {
    if (Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    } else {
      context.go('/course/${Uri.encodeComponent(widget.packageId)}');
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ext = context.qmColors;
    final width = MediaQuery.sizeOf(context).width;
    final isDualPane = QingMeiBreakpoints.supportsMasterDetail(width);
    final isPhone = QingMeiBreakpoints.isPhone(width);
    final padH = isPhone ? 12.0 : 20.0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Top studio header bar
        Padding(
          padding: EdgeInsets.fromLTRB(padH, 12, padH, 8),
          child: Row(
            children: [
              IconButton.outlined(
                tooltip: '返回课程目录',
                visualDensity: VisualDensity.compact,
                onPressed: _goBack,
                icon: const Icon(Icons.arrow_back_rounded, size: 19),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _activeLessonTitle?.isNotEmpty == true
                          ? _activeLessonTitle!
                          : '课时学习室',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context)
                          .textTheme
                          .titleMedium
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    Text(
                      '当前进度 ${formatDurationSecs(_currentPositionSecs)}'
                      '${_playInfo != null && _playInfo!.durationSecs > 0 ? ' / ${formatDurationSecs(_playInfo!.durationSecs)}' : ''}',
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                            color: cs.onSurfaceVariant,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                    ),
                  ],
                ),
              ),
              IconButton.outlined(
                tooltip: '刷新课时数据',
                visualDensity: VisualDensity.compact,
                onPressed: () => _loadLessonBundle(_activeLessonId),
                icon: const Icon(Icons.refresh_rounded, size: 18),
              ),
            ],
          ),
        ),
        Divider(color: ext.borderSubtle, height: 1),
        Expanded(
          child: isDualPane
              ? _buildDualCabinLayout(context, cs, ext)
              : _buildStackedPhoneLayout(context, cs, ext, padH),
        ),
      ],
    );
  }

  Widget _buildDualCabinLayout(
    BuildContext context,
    ColorScheme cs,
    QingMeiColors ext,
  ) {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Left 62%: Player + lesson header + after-class exercises
          Expanded(
            flex: 62,
            child: ListView(
              padding: const EdgeInsets.only(right: 12),
              children: [
                _buildPlayerSection(context, cs, ext),
                const SizedBox(height: 16),
                _buildAfterClassExercisesSection(context, cs, ext),
              ],
            ),
          ),
          // Right 38%: 5-tab NotebookLM Studio study panel
          Expanded(
            flex: 38,
            child: Container(
              decoration: BoxDecoration(
                color: ext.surfaceContainerLow,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: ext.borderSubtle),
              ),
              clipBehavior: Clip.antiAlias,
              child: _buildStudyTabsPanel(context, cs, ext),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStackedPhoneLayout(
    BuildContext context,
    ColorScheme cs,
    QingMeiColors ext,
    double padH,
  ) {
    return ListView(
      padding: EdgeInsets.fromLTRB(padH, 12, padH, 24),
      children: [
        _buildPlayerSection(context, cs, ext),
        const SizedBox(height: 14),
        Container(
          height: 460,
          decoration: BoxDecoration(
            color: ext.surfaceContainerLow,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: ext.borderSubtle),
          ),
          clipBehavior: Clip.antiAlias,
          child: _buildStudyTabsPanel(context, cs, ext),
        ),
        const SizedBox(height: 14),
        _buildAfterClassExercisesSection(context, cs, ext),
      ],
    );
  }

  Widget _buildPlayerSection(
    BuildContext context,
    ColorScheme cs,
    QingMeiColors ext,
  ) {
    if (_loadingPlay) {
      return const QingMeiSectionCard(
        child: SizedBox(
          height: 220,
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircularProgressIndicator(strokeWidth: 2.2),
                SizedBox(height: 12),
                Text('正在获取视频播放凭证...'),
              ],
            ),
          ),
        ),
      );
    }

    if (_playError != null || _playInfo == null) {
      return QingMeiSectionCard(
        child: QingMeiErrorView(
          error: _playError ?? '未获取到播放信息',
          onRetry: () => _loadLessonBundle(_activeLessonId),
        ),
      );
    }

    final info = _playInfo!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LessonPlayerWidget(
          playInfo: info,
          controller: _playerController,
          onPositionChanged: (secs) {
            if (mounted && secs != _currentPositionSecs) {
              setState(() => _currentPositionSecs = secs);
            }
          },
        ),
        const SizedBox(height: 12),
        QingMeiSectionCard(
          padding: const EdgeInsets.all(14),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.smart_display_rounded, size: 18, color: cs.primary),
                  const SizedBox(width: 8),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 420),
                    child: Text(
                      info.title.isNotEmpty
                          ? info.title
                          : (_activeLessonTitle ?? '当前课时'),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context)
                          .textTheme
                          .titleSmall
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  if (info.hasBuy)
                    Chip(
                      avatar: Icon(Icons.verified_rounded, size: 15, color: ext.success),
                      label: const Text('已购正式课', style: TextStyle(fontSize: 11.5)),
                      visualDensity: VisualDensity.compact,
                    )
                  else if (info.audition)
                    Chip(
                      avatar: Icon(Icons.visibility_outlined, size: 15, color: cs.primary),
                      label: const Text('免费试听', style: TextStyle(fontSize: 11.5)),
                      visualDensity: VisualDensity.compact,
                    ),
                  if (info.durationSecs > 0)
                    Chip(
                      avatar: const Icon(Icons.timer_outlined, size: 15),
                      label: Text(
                        formatDurationSecs(info.durationSecs),
                        style: const TextStyle(fontSize: 11.5),
                      ),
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

  Widget _buildAfterClassExercisesSection(
    BuildContext context,
    ColorScheme cs,
    QingMeiColors ext,
  ) {
    return QingMeiSectionCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.fact_check_outlined, size: 18, color: cs.primary),
              const SizedBox(width: 8),
              Text(
                '随堂课后练习',
                style: Theme.of(context)
                    .textTheme
                    .titleSmall
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
              const Spacer(),
              if (_exercises.isNotEmpty)
                Text(
                  '${_exercises.length} 套练习',
                  style: Theme.of(context)
                      .textTheme
                      .labelSmall
                      ?.copyWith(color: cs.onSurfaceVariant),
                ),
            ],
          ),
          const SizedBox(height: 12),
          if (_loadingExercises)
            const LinearProgressIndicator(minHeight: 3)
          else if (_exercises.isEmpty)
            Text(
              '本讲暂无配套课后练习。',
              style: Theme.of(context)
                  .textTheme
                  .bodySmall
                  ?.copyWith(color: cs.onSurfaceVariant),
            )
          else
            Column(
              children: [
                for (final ex in _exercises)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Material(
                      color: ext.surfacePaper,
                      borderRadius: BorderRadius.circular(14),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: () {
                          final pid = Uri.encodeComponent(
                              ex.paperId.isNotEmpty ? ex.paperId : ex.exerciseId);
                          final t = Uri.encodeComponent(ex.title);
                          context.push('/exercise/$pid?title=$t');
                        },
                        child: Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: ext.borderSubtle),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      ex.title,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w600,
                                        fontSize: 13.5,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      '已做 ${ex.doneCount}/${ex.questionCount} 题'
                                      '${ex.accuracy != null ? ' · 正确率 ${ex.accuracy!.toStringAsFixed(0)}%' : ''}',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: cs.onSurfaceVariant,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              FilledButton.tonal(
                                onPressed: () {
                                  final pid = Uri.encodeComponent(ex.paperId.isNotEmpty
                                      ? ex.paperId
                                      : ex.exerciseId);
                                  final t = Uri.encodeComponent(ex.title);
                                  context.push('/exercise/$pid?title=$t');
                                },
                                style: FilledButton.styleFrom(
                                  visualDensity: VisualDensity.compact,
                                ),
                                child: const Text('去刷题'),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _buildStudyTabsPanel(
    BuildContext context,
    ColorScheme cs,
    QingMeiColors ext,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          color: ext.surfacePaper,
          child: TabBar(
            controller: _tabController,
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            dividerColor: ext.borderSubtle,
            tabs: const [
              Tab(text: '目录'),
              Tab(text: 'AI 重点'),
              Tab(text: '随堂笔记'),
              Tab(text: '讲义 PDF'),
              Tab(text: '播放榜'),
            ],
          ),
        ),
        Expanded(
          child: TabBarView(
            controller: _tabController,
            children: [
              _buildCatalogTab(context, cs, ext),
              _buildAiSummaryTab(context, cs, ext),
              _buildNotesTab(context, cs, ext),
              _buildWaresTab(context, cs, ext),
              _buildRankTab(context, cs, ext),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildCatalogTab(
    BuildContext context,
    ColorScheme cs,
    QingMeiColors ext,
  ) {
    if (_loadingCatalog) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }
    if (_chapters.isEmpty) {
      return const QingMeiEmptyView(
        icon: Icons.toc_rounded,
        title: '暂无目录',
        subtitle: '当前课程包未返回章节列表。',
      );
    }

    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        for (final ch in _chapters) _buildCatalogChapter(ch, cs, ext),
      ],
    );
  }

  Widget _buildCatalogChapter(
    CourseChapterNode ch,
    ColorScheme cs,
    QingMeiColors ext,
  ) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
            child: Text(
              ch.title,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: cs.onSurfaceVariant,
              ),
            ),
          ),
          for (final sub in ch.children) _buildCatalogChapter(sub, cs, ext),
          for (final lesson in ch.lessons) ...[
            Builder(
              builder: (context) {
                final isCurrent = lesson.lessonId == _activeLessonId;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Material(
                    color: isCurrent ? cs.primaryContainer : ext.surfacePaper,
                    borderRadius: BorderRadius.circular(12),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: () {
                        if (!isCurrent) {
                          _activeLessonTitle = lesson.title;
                          _loadLessonBundle(lesson.lessonId);
                        }
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: isCurrent ? cs.primary : ext.borderSubtle,
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              isCurrent
                                  ? Icons.equalizer_rounded
                                  : (lesson.isLearned
                                      ? Icons.check_circle_rounded
                                      : Icons.play_circle_outline_rounded),
                              size: 18,
                              color: isCurrent
                                  ? cs.primary
                                  : (lesson.isLearned
                                      ? ext.success
                                      : cs.onSurfaceVariant),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                lesson.title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight:
                                      isCurrent ? FontWeight.w700 : FontWeight.w500,
                                  color: isCurrent
                                      ? cs.onPrimaryContainer
                                      : cs.onSurface,
                                ),
                              ),
                            ),
                            if (lesson.durationSecs > 0) ...[
                              const SizedBox(width: 6),
                              Text(
                                formatDurationSecs(lesson.durationSecs),
                                style: TextStyle(
                                  fontSize: 11,
                                  color: isCurrent
                                      ? cs.onPrimaryContainer
                                      : cs.onSurfaceVariant,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildAiSummaryTab(
    BuildContext context,
    ColorScheme cs,
    QingMeiColors ext,
  ) {
    if (_loadingAi) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }
    final summary = _aiSummary;
    if (summary == null ||
        ((summary.summaryText?.isEmpty ?? true) &&
            (summary.outlineHtml?.isEmpty ?? true) &&
            summary.knowledgeNodes.isEmpty)) {
      return const QingMeiEmptyView(
        icon: Icons.auto_awesome_outlined,
        title: '暂无 AI 重点提炼',
        subtitle: '当前视频尚未生成 AI 知识节点或未携带腾讯云 fileId。',
      );
    }

    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        if (summary.summaryText != null && summary.summaryText!.isNotEmpty) ...[
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: ext.surfacePaper,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: ext.borderSubtle),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.auto_awesome_rounded, size: 16, color: cs.primary),
                    const SizedBox(width: 6),
                    const Text(
                      '本讲核心摘要',
                      style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  summary.summaryText!,
                  style: const TextStyle(fontSize: 13, height: 1.55),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],
        if (summary.knowledgeNodes.isNotEmpty) ...[
          Text(
            '点击时间戳直达视频节点（${summary.knowledgeNodes.length} 个考点）',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: cs.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 8),
          for (final node in summary.knowledgeNodes)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Material(
                color: ext.surfacePaper,
                borderRadius: BorderRadius.circular(14),
                child: InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: () async {
                    await _playerController.seekTo(node.startSecs);
                    if (context.mounted) {
                      showQingMeiSnackBar(
                        context,
                        '已跳转至 ${formatDurationSecs(node.startSecs)} · ${node.title}',
                      );
                    }
                  },
                  child: Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: ext.borderSubtle),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: cs.primaryContainer,
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.play_arrow_rounded,
                                    size: 14,
                                    color: cs.onPrimaryContainer,
                                  ),
                                  const SizedBox(width: 2),
                                  Text(
                                    formatDurationSecs(node.startSecs),
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w700,
                                      color: cs.onPrimaryContainer,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                node.title,
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                        if (node.summary != null && node.summary!.isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Text(
                            node.summary!,
                            style: TextStyle(
                              fontSize: 12,
                              color: cs.onSurfaceVariant,
                              height: 1.45,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
        if (summary.outlineHtml != null && summary.outlineHtml!.trim().isNotEmpty) ...[
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: ext.surfacePaper,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: ext.borderSubtle),
            ),
            child: RichHtmlView(html: summary.outlineHtml!, fontSize: 13.5),
          ),
        ],
      ],
    );
  }

  Widget _buildNotesTab(
    BuildContext context,
    ColorScheme cs,
    QingMeiColors ext,
  ) {
    if (_loadingNote) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }

    return Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              OutlinedButton.icon(
                onPressed: _insertTimestampToNote,
                icon: const Icon(Icons.more_time_rounded, size: 17),
                label: Text(
                  '插入当前时间戳 (${formatDurationSecs(_currentPositionSecs)})',
                ),
                style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                ),
              ),
              FilledButton.icon(
                onPressed: _savingNote ? null : _saveNote,
                icon: _savingNote
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.save_outlined, size: 17),
                label: Text(_savingNote ? '保存中...' : '保存笔记'),
                style: FilledButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                ),
              ),
            ],
          ),
          if (_noteItem != null && _noteItem!.updatedAt.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              '上次保存：${formatTimestamp(_noteItem!.updatedAt)}',
              style: TextStyle(fontSize: 11.5, color: cs.onSurfaceVariant),
            ),
          ],
          const SizedBox(height: 10),
          Expanded(
            child: TextField(
              controller: _noteController,
              maxLines: null,
              expands: true,
              textAlignVertical: TextAlignVertical.top,
              decoration: InputDecoration(
                hintText: '在此记录随堂法条要点、易混对比或老师口诀...\n点击上方按钮可一键插入当前视频播放时间戳。',
                fillColor: ext.surfacePaper,
                alignLabelWithHint: true,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildWaresTab(
    BuildContext context,
    ColorScheme cs,
    QingMeiColors ext,
  ) {
    if (_loadingWares) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }
    if (_wares.isEmpty) {
      return const QingMeiEmptyView(
        icon: Icons.picture_as_pdf_outlined,
        title: '本讲暂无配套讲义',
        subtitle: '当前课时未关联 PDF 讲义或课件资料。',
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.all(14),
      itemCount: _wares.length,
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (context, index) {
        final ware = _wares[index];
        final isDownloading = _downloadingWareIds.contains(ware.id);
        final isCached =
            ware.localCachedPath != null && ware.localCachedPath!.isNotEmpty;

        return Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: ext.surfacePaper,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: ext.borderSubtle),
          ),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: cs.primaryContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  Icons.picture_as_pdf_rounded,
                  size: 20,
                  color: cs.onPrimaryContainer,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      ware.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      [
                        if (ware.fileType?.isNotEmpty == true)
                          ware.fileType!.toUpperCase(),
                        if (ware.fileSizeBytes != null && ware.fileSizeBytes! > 0)
                          formatBytes(ware.fileSizeBytes!),
                        if (isCached) '已缓存本地',
                      ].join(' · '),
                      style: TextStyle(fontSize: 11.5, color: cs.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              FilledButton.tonalIcon(
                onPressed: isDownloading ? null : () => _openOrDownloadWare(ware),
                icon: isDownloading
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Icon(
                        isCached ? Icons.open_in_new_rounded : Icons.download_rounded,
                        size: 16,
                      ),
                label: Text(isCached ? '打开' : '缓存'),
                style: FilledButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildRankTab(
    BuildContext context,
    ColorScheme cs,
    QingMeiColors ext,
  ) {
    final board = _rankBoard;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final period in RankPeriod.values) ...[
                  ChoiceChip(
                    selected: _rankPeriod == period,
                    showCheckmark: false,
                    label: Text(period.label),
                    visualDensity: VisualDensity.compact,
                    onSelected: (_) {
                      if (_rankPeriod != period) {
                        setState(() => _rankPeriod = period);
                        _loadRank();
                      }
                    },
                  ),
                  const SizedBox(width: 6),
                ],
              ],
            ),
          ),
        ),
        if (board?.myRank != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: cs.primaryContainer.withValues(alpha: 0.7),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.emoji_events_rounded,
                    size: 18,
                    color: cs.onPrimaryContainer,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '我的排名：第 ${board!.myRank!.rank} 名 · ${board.myRank!.nickname}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: cs.onPrimaryContainer,
                      ),
                    ),
                  ),
                  Text(
                    formatDurationSecs(board.myRank!.durationSecs),
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: cs.onPrimaryContainer,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
          ),
        Expanded(
          child: _loadingRank
              ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
              : (board == null || board.entries.isEmpty)
                  ? const QingMeiEmptyView(
                      icon: Icons.leaderboard_outlined,
                      title: '暂无播放排行数据',
                      subtitle: '切换日榜、周榜、月榜或总榜查看更多学习榜单。',
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(12, 4, 12, 14),
                      itemCount: board.entries.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 6),
                      itemBuilder: (context, idx) {
                        final entry = board.entries[idx];
                        return Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 9,
                          ),
                          decoration: BoxDecoration(
                            color: entry.isMe
                                ? cs.secondaryContainer.withValues(alpha: 0.75)
                                : ext.surfacePaper,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: ext.borderSubtle),
                          ),
                          child: Row(
                            children: [
                              SizedBox(
                                width: 28,
                                child: Text(
                                  '#${entry.rank}',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w800,
                                    color: entry.rank <= 3
                                        ? cs.primary
                                        : cs.onSurfaceVariant,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ),
                              if (entry.avatarUrl != null &&
                                  entry.avatarUrl!.isNotEmpty)
                                ClipOval(
                                  child: CachedNetworkImage(
                                    imageUrl: entry.avatarUrl!,
                                    width: 28,
                                    height: 28,
                                    fit: BoxFit.cover,
                                    errorWidget: (_, _, _) => CircleAvatar(
                                      radius: 14,
                                      backgroundColor: ext.surfaceContainerHigh,
                                      child: const Icon(Icons.person_rounded, size: 16),
                                    ),
                                  ),
                                )
                              else
                                CircleAvatar(
                                  radius: 14,
                                  backgroundColor: ext.surfaceContainerHigh,
                                  child: const Icon(Icons.person_rounded, size: 16),
                                ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  entry.nickname,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                formatDurationSecs(entry.durationSecs),
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: cs.onSurfaceVariant,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
        ),
      ],
    );
  }
}
