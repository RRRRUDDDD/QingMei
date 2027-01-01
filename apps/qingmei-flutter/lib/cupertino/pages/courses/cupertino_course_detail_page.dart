import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/models/models.dart';
import '../../../core/state/app_providers.dart';
import '../../../core/theme/cupertino_theme.dart';
import '../../../core/theme/qingmei_theme.dart' show QingMeiBreakpoints;
import '../../../core/utils/formatters.dart';
import '../../widgets/cupertino_state_views.dart';

/// Pure Apple HIG Course Package Detail page with expandable chapter hierarchy.
class CupertinoCourseDetailPage extends ConsumerStatefulWidget {
  const CupertinoCourseDetailPage({
    super.key,
    required this.packageId,
    this.courseTitle,
    this.skuId,
  });

  final String packageId;
  final String? courseTitle;
  final String? skuId;

  @override
  ConsumerState<CupertinoCourseDetailPage> createState() =>
      _CupertinoCourseDetailPageState();
}

class _CupertinoCourseDetailPageState
    extends ConsumerState<CupertinoCourseDetailPage> {
  bool _loading = true;
  Object? _error;
  CoursePackageDetail? _detail;
  List<CourseChapterNode> _chapters = const [];
  final Set<String> _expandedIds = <String>{};

  @override
  void initState() {
    super.initState();
    Future.microtask(_load);
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final api = ref.read(qingMeiApiProvider);
      final detail = await api.coursePackageDetail(
        widget.packageId,
        skuId: widget.skuId,
      );
      final resolvedSku = detail.skuId ?? widget.skuId;
      List<CourseChapterNode> chapters = detail.chapters;
      if (chapters.isEmpty) {
        try {
          chapters = await api.courseMainVideos(
            widget.packageId,
            skuId: resolvedSku,
          );
        } catch (_) {}
      }
      if (!mounted) return;
      setState(() {
        _detail = detail;
        _chapters = chapters;
        if (chapters.isNotEmpty) {
          _expandedIds.add(chapters.first.id);
        }
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  void _openLesson(CourseLessonNode lesson) {
    final pkgEnc = Uri.encodeComponent(widget.packageId);
    final lessonEnc = Uri.encodeComponent(lesson.lessonId);
    final params = <String, String>{
      'title': lesson.title,
      if (_detail?.courseId.isNotEmpty == true) 'courseId': _detail!.courseId,
      if ((_detail?.skuId ?? widget.skuId)?.isNotEmpty == true)
        'specId': (_detail?.skuId ?? widget.skuId)!,
      if (lesson.isSubVideo) 'isSubVideo': 'true',
      if (lesson.isLive) 'isLive': 'true',
    };
    context.push(
      '/course/$pkgEnc/lesson/$lessonEnc?${Uri(queryParameters: params).query}',
    );
  }

  void _openDailyQuestion(String title) {
    final pkgEnc = Uri.encodeComponent(widget.packageId);
    final sku = _detail?.skuId ?? widget.skuId;
    final params = <String, String>{
      'title': title,
      if (sku != null && sku.isNotEmpty) 'skuId': sku,
    };
    context.push(
      '/course/$pkgEnc/daily-question?${Uri(queryParameters: params).query}',
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.qmCupertino;
    final width = MediaQuery.sizeOf(context).width;
    final isPhone = QingMeiBreakpoints.isPhone(width);
    final padH = isPhone ? 16.0 : 28.0;
    final title = _detail?.title.isNotEmpty == true
        ? _detail!.title
        : (widget.courseTitle ?? '课程详情');

    return CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        CupertinoSliverRefreshControl(onRefresh: _load),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(padH, isPhone ? 12 : 22, padH, 32),
          sliver: SliverList(
            delegate: SliverChildListDelegate([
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
                          const Text('我的课程', style: TextStyle(fontSize: 14)),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                CupertinoPageHeader(
                  title: title,
                  subtitle: _detail != null
                      ? '已学 ${_detail!.learnedLessons}/${_detail!.totalLessons} 讲'
                      : null,
                  leadingIcon: CupertinoIcons.play_rectangle_fill,
                  actions: [
                    CupertinoButton.tinted(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      minimumSize: Size.zero,
                      onPressed: () => _openDailyQuestion(title),
                      child: const Text('每日一题', style: TextStyle(fontSize: 13)),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
              ],
              if (_loading)
                const CupertinoLoadingView()
              else if (_error != null)
                CupertinoErrorView(error: _error!, onRetry: _load)
              else ...[
                if (_detail != null) ...[
                  CupertinoGroupedCard(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (isPhone) ...[
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  title,
                                  style: TextStyle(
                                    fontSize: 17,
                                    fontWeight: FontWeight.w700,
                                    color: p.label,
                                    decoration: TextDecoration.none,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              CupertinoButton.tinted(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 5,
                                ),
                                minimumSize: Size.zero,
                                onPressed: () => _openDailyQuestion(title),
                                child: const Text(
                                  '每日一题',
                                  style: TextStyle(fontSize: 12.5),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                        ],
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: [
                            CupertinoPillBadge(
                              icon: CupertinoIcons.play_circle,
                              label:
                                  '共 ${_detail!.totalLessons} 讲 · 已学 ${_detail!.learnedLessons} 讲',
                              color: p.accent,
                            ),
                            for (final t in _detail!.teachers.take(4))
                              CupertinoPillBadge(
                                icon: CupertinoIcons.person_fill,
                                label: t.name,
                                color: p.indigo,
                              ),
                          ],
                        ),
                        if (_detail!.subtitle?.isNotEmpty == true) ...[
                          const SizedBox(height: 8),
                          Text(
                            _detail!.subtitle!,
                            style: TextStyle(
                              fontSize: 13.5,
                              color: p.secondaryLabel,
                              decoration: TextDecoration.none,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 18),
                ],
                const CupertinoSectionHeader(title: '课程章节'),
                if (_chapters.isEmpty)
                  const CupertinoEmptyView(
                    icon: CupertinoIcons.list_bullet,
                    title: '暂无课时目录',
                  )
                else
                  for (final ch in _chapters) ...[
                    _buildChapterCard(ch, p, depth: 0),
                    const SizedBox(height: 10),
                  ],
              ],
            ]),
          ),
        ),
      ],
    );
  }

  Widget _buildChapterCard(
    CourseChapterNode ch,
    QingMeiCupertinoPalette p, {
    required int depth,
  }) {
    final expanded = _expandedIds.contains(ch.id);
    return CupertinoGroupedCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              setState(() {
                if (!_expandedIds.remove(ch.id)) {
                  _expandedIds.add(ch.id);
                }
              });
            },
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          ch.title,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: p.label,
                            decoration: TextDecoration.none,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${ch.learnedCount}/${ch.lessonCount} 讲',
                          style: TextStyle(
                            fontSize: 12,
                            color: p.secondaryLabel,
                            decoration: TextDecoration.none,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    expanded
                        ? CupertinoIcons.chevron_up
                        : CupertinoIcons.chevron_down,
                    size: 16,
                    color: p.secondaryLabel,
                  ),
                ],
              ),
            ),
          ),
          if (expanded) ...[
            Container(
              height: QingMeiCupertinoMetrics.hairline,
              color: p.separator,
            ),
            for (final lesson in ch.lessons)
              CupertinoListTile.notched(
                leading: Icon(
                  lesson.isLearned
                      ? CupertinoIcons.checkmark_circle_fill
                      : CupertinoIcons.play_circle_fill,
                  size: 20,
                  color: lesson.isLearned ? p.success : p.accent,
                ),
                title: Text(
                  lesson.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 14),
                ),
                subtitle: Text(
                  [
                    if (lesson.durationSecs > 0)
                      formatDurationSecs(lesson.durationSecs),
                    if (lesson.hasWare) '含讲义',
                    if (lesson.hasExercise) '课后练',
                    if (lesson.aiKnowledgeCount > 0)
                      'AI 考点 ${lesson.aiKnowledgeCount}',
                  ].join(' · '),
                ),
                trailing: const CupertinoListTileChevron(),
                onTap: () => _openLesson(lesson),
              ),
            for (final sub in ch.children)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 6, 12, 8),
                child: _buildChapterCard(sub, p, depth: depth + 1),
              ),
          ],
        ],
      ),
    );
  }
}
