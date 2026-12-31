import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/models/models.dart';
import '../../core/state/app_providers.dart';
import '../../core/theme/qingmei_theme.dart';
import '../../core/utils/formatters.dart';
import '../../widgets/rich_content.dart';
import '../../widgets/state_views.dart';

/// Course package detail page with Hero banner, teacher capsules, and expandable chapter/lesson tree.
class CourseDetailPage extends ConsumerStatefulWidget {
  const CourseDetailPage({
    super.key,
    required this.packageId,
    this.courseTitle,
    this.skuId,
  });

  final String packageId;
  final String? courseTitle;
  final String? skuId;

  @override
  ConsumerState<CourseDetailPage> createState() => _CourseDetailPageState();
}

class _CourseDetailPageState extends ConsumerState<CourseDetailPage> {
  CoursePackageDetail? _detail;
  List<CourseChapterNode> _chapters = const [];
  final Set<String> _expandedChapterIds = <String>{};
  final Map<String, List<CourseLessonNode>> _subVideosByLessonId = {};
  final Set<String> _loadingSubVideoIds = <String>{};
  final Set<String> _expandedSubVideoIds = <String>{};
  bool _showIntro = false;
  bool _loading = true;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _loadDetail();
  }

  Future<void> _loadDetail() async {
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
        _loading = false;
        _expandedChapterIds.clear();
        if (chapters.isNotEmpty) {
          _expandedChapterIds.add(chapters.first.id);
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  CourseLessonNode? _findFirstLesson(List<CourseChapterNode> nodes, {bool preferUnlearned = true}) {
    CourseLessonNode? firstAny;
    CourseLessonNode? search(List<CourseChapterNode> list) {
      for (final ch in list) {
        for (final lesson in ch.lessons) {
          firstAny ??= lesson;
          if (!preferUnlearned || !lesson.isLearned) {
            return lesson;
          }
        }
        final nested = search(ch.children);
        if (nested != null) return nested;
      }
      return null;
    }

    return search(nodes) ?? firstAny;
  }

  Future<void> _toggleSubVideos(CourseLessonNode lesson) async {
    final lid = lesson.lessonId;
    if (_expandedSubVideoIds.contains(lid)) {
      setState(() => _expandedSubVideoIds.remove(lid));
      return;
    }
    setState(() => _expandedSubVideoIds.add(lid));
    if (_subVideosByLessonId.containsKey(lid) ||
        _loadingSubVideoIds.contains(lid)) {
      return;
    }
    setState(() => _loadingSubVideoIds.add(lid));
    try {
      final resolvedSku = (_detail?.skuId?.isNotEmpty ?? false)
          ? _detail!.skuId
          : widget.skuId;
      final subs = await ref.read(qingMeiApiProvider).courseSubVideos(
            widget.packageId,
            lid,
            skuId: resolvedSku,
          );
      if (!mounted) return;
      setState(() {
        _subVideosByLessonId[lid] = subs;
        _loadingSubVideoIds.remove(lid);
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loadingSubVideoIds.remove(lid));
      showQingMeiSnackBar(context, '加载子课节失败：$e', isError: true);
    }
  }

  Future<void> _openLiveLesson(CourseLessonNode lesson) async {
    final detail = _detail;
    final courseId = (detail?.courseId.isNotEmpty ?? false)
        ? detail!.courseId
        : widget.packageId;
    final resolvedSku = (detail?.skuId?.isNotEmpty ?? false)
        ? detail!.skuId!
        : (widget.skuId ?? '');
    final serial = (lesson.videoId?.isNotEmpty ?? false)
        ? lesson.videoId!
        : lesson.lessonId;
    try {
      final entry = await ref.read(qingMeiApiProvider).courseLiveEntry(
            serial,
            courseId,
            skuId: resolvedSku.isNotEmpty ? resolvedSku : null,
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
      showQingMeiSnackBar(context, '暂未获取到直播间入口，将尝试进入录播回放');
    } catch (_) {
      if (!mounted) return;
      showQingMeiSnackBar(context, '直播尚未开播或已转为录播，正在进入课时页');
    }
    _openLesson(lesson, bypassLiveCheck: true);
  }

  void _openLesson(CourseLessonNode lesson, {bool bypassLiveCheck = false}) {
    if (lesson.isLive && !bypassLiveCheck) {
      _openLiveLesson(lesson);
      return;
    }
    final detail = _detail;
    final courseId = (detail?.courseId.isNotEmpty ?? false)
        ? detail!.courseId
        : widget.packageId;
    final resolvedSku = (detail?.skuId?.isNotEmpty ?? false)
        ? detail!.skuId!
        : (widget.skuId ?? '');
    final pkgEnc = Uri.encodeComponent(widget.packageId);
    final lessonEnc = Uri.encodeComponent(lesson.lessonId);
    final params = <String, String>{
      'courseId': courseId,
      'title': lesson.title,
      if (resolvedSku.isNotEmpty) 'specId': resolvedSku,
      if (lesson.isSubVideo) 'isSubVideo': 'true',
      if (lesson.isLive) 'isLive': 'true',
    };
    context.push('/course/$pkgEnc/lesson/$lessonEnc?${Uri(queryParameters: params).query}');
  }

  void _goBack() {
    if (Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    } else {
      context.go('/courses');
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ext = context.qmColors;
    final width = MediaQuery.sizeOf(context).width;
    final isPhone = QingMeiBreakpoints.isPhone(width);
    final padH = isPhone ? 14.0 : 24.0;
    final displayTitle = _detail?.title.isNotEmpty == true
        ? _detail!.title
        : (widget.courseTitle ?? '课程详情');

    return RefreshIndicator(
      onRefresh: _loadDetail,
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverPadding(
            padding: EdgeInsets.fromLTRB(padH, 16, padH, 12),
            sliver: SliverToBoxAdapter(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1080),
                  child: Row(
                    children: [
                      IconButton.outlined(
                        tooltip: '返回',
                        onPressed: _goBack,
                        icon: const Icon(Icons.arrow_back_rounded, size: 19),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          displayTitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context)
                              .textTheme
                              .titleLarge
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                      ),
                      FilledButton.tonalIcon(
                        onPressed: () {
                          final pkgEnc = Uri.encodeComponent(widget.packageId);
                          final sku = _detail?.skuId ?? widget.skuId;
                          final params = <String, String>{
                            'title': displayTitle,
                            if (sku != null && sku.isNotEmpty) 'skuId': sku,
                          };
                          context.push(
                            '/course/$pkgEnc/daily-question?${Uri(queryParameters: params).query}',
                          );
                        },
                        icon: const Icon(Icons.edit_calendar_rounded, size: 17),
                        label: const Text('每日一题'),
                      ),
                      const SizedBox(width: 8),
                      IconButton.outlined(
                        tooltip: '刷新',
                        onPressed: _loading ? null : _loadDetail,
                        icon: const Icon(Icons.refresh_rounded, size: 19),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (_loading)
            const SliverFillRemaining(
              hasScrollBody: false,
              child: QingMeiLoadingView(message: '加载中...'),
            )
          else if (_error != null && _detail == null)
            SliverFillRemaining(
              hasScrollBody: false,
              child: QingMeiErrorView(error: _error!, onRetry: _loadDetail),
            )
          else if (_detail != null)
            SliverPadding(
              padding: EdgeInsets.fromLTRB(padH, 4, padH, 32),
              sliver: SliverToBoxAdapter(
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1080),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _buildHeroBanner(context, _detail!, isPhone, cs, ext),
                        if (_detail!.introHtml != null &&
                            _detail!.introHtml!.trim().isNotEmpty) ...[
                          const SizedBox(height: 14),
                          QingMeiSectionCard(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                InkWell(
                                  onTap: () => setState(() => _showIntro = !_showIntro),
                                  borderRadius: BorderRadius.circular(10),
                                  child: Row(
                                    children: [
                                      Icon(
                                        Icons.description_outlined,
                                        size: 18,
                                        color: cs.primary,
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          '课程简介',
                                          style: Theme.of(context)
                                              .textTheme
                                              .titleSmall
                                              ?.copyWith(fontWeight: FontWeight.w700),
                                        ),
                                      ),
                                      Icon(
                                        _showIntro
                                            ? Icons.expand_less_rounded
                                            : Icons.expand_more_rounded,
                                        color: cs.onSurfaceVariant,
                                      ),
                                    ],
                                  ),
                                ),
                                if (_showIntro) ...[
                                  const SizedBox(height: 12),
                                  RichHtmlView(html: _detail!.introHtml!),
                                ],
                              ],
                            ),
                          ),
                        ],
                        const SizedBox(height: 20),
                        Row(
                          children: [
                            Icon(Icons.toc_rounded, size: 20, color: cs.primary),
                            const SizedBox(width: 8),
                            Text(
                              '课程目录',
                              style: Theme.of(context)
                                  .textTheme
                                  .titleMedium
                                  ?.copyWith(fontWeight: FontWeight.w700),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              '共 ${_chapters.length} 章',
                              style: Theme.of(context)
                                  .textTheme
                                  .bodySmall
                                  ?.copyWith(color: cs.onSurfaceVariant),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        if (_chapters.isEmpty)
                          const QingMeiSectionCard(
                            child: QingMeiEmptyView(
                              icon: Icons.video_library_outlined,
                              title: '暂无课时',
                            ),
                          )
                        else
                          for (final ch in _chapters) ...[
                            _buildChapterCard(context, ch, depth: 0),
                            const SizedBox(height: 12),
                          ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildHeroBanner(
    BuildContext context,
    CoursePackageDetail detail,
    bool isPhone,
    ColorScheme cs,
    QingMeiColors ext,
  ) {
    final progress = detail.totalLessons > 0
        ? (detail.learnedLessons / detail.totalLessons).clamp(0.0, 1.0)
        : 0.0;
    final pct = (progress * 100).round();
    final nextLesson = _findFirstLesson(_chapters);

    final cover = ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: AspectRatio(
        aspectRatio: 16 / 9,
        child: detail.coverUrl != null && detail.coverUrl!.isNotEmpty
            ? CachedNetworkImage(
                imageUrl: detail.coverUrl!,
                fit: BoxFit.cover,
                errorWidget: (_, _, _) => _heroPlaceholder(cs),
              )
            : _heroPlaceholder(cs),
      ),
    );

    final info = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          detail.title,
          style: Theme.of(context).textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w700,
                height: 1.3,
              ),
        ),
        if (detail.subtitle != null && detail.subtitle!.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(
            detail.subtitle!,
            style: Theme.of(context)
                .textTheme
                .bodyMedium
                ?.copyWith(color: cs.onSurfaceVariant),
          ),
        ],
        if (detail.learnedRuleDesc != null && detail.learnedRuleDesc!.isNotEmpty) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: cs.primaryContainer.withValues(alpha: 0.55),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.verified_outlined, size: 15, color: cs.onPrimaryContainer),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    detail.learnedRuleDesc!,
                    style: TextStyle(
                      fontSize: 12,
                      color: cs.onPrimaryContainer,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
        if (detail.teachers.isNotEmpty) ...[
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final t in detail.teachers) _TeacherCapsule(teacher: t),
            ],
          ),
        ],
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        '学习进度',
                        style: Theme.of(context)
                            .textTheme
                            .labelMedium
                            ?.copyWith(color: cs.onSurfaceVariant),
                      ),
                      const Spacer(),
                      Text(
                        '${detail.learnedLessons} / ${detail.totalLessons} 讲 ($pct%)',
                        style: Theme.of(context).textTheme.labelMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                              color: cs.primary,
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: LinearProgressIndicator(
                      value: progress,
                      minHeight: 7,
                      backgroundColor: ext.surfaceContainerHigh,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        if (nextLesson != null) ...[
          const SizedBox(height: 14),
          FilledButton.icon(
            onPressed: () => _openLesson(nextLesson),
            icon: const Icon(Icons.play_arrow_rounded, size: 20),
            label: Text(
              detail.learnedLessons > 0 ? '继续学习：${nextLesson.title}' : '开始学习',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ],
    );

    return QingMeiSectionCard(
      padding: EdgeInsets.all(isPhone ? 16 : 20),
      child: isPhone
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                cover,
                const SizedBox(height: 16),
                info,
              ],
            )
          : Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(width: 300, child: cover),
                const SizedBox(width: 22),
                Expanded(child: info),
              ],
            ),
    );
  }

  Widget _heroPlaceholder(ColorScheme cs) {
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [cs.primaryContainer, cs.secondaryContainer],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Center(
        child: Icon(
          Icons.ondemand_video_rounded,
          size: 46,
          color: cs.onPrimaryContainer.withValues(alpha: 0.7),
        ),
      ),
    );
  }

  Widget _buildChapterCard(
    BuildContext context,
    CourseChapterNode chapter, {
    required int depth,
  }) {
    final cs = Theme.of(context).colorScheme;
    final ext = context.qmColors;
    final isExpanded = _expandedChapterIds.contains(chapter.id);

    final header = InkWell(
      borderRadius: BorderRadius.circular(depth == 0 ? 20 : 14),
      onTap: () {
        setState(() {
          if (!_expandedChapterIds.remove(chapter.id)) {
            _expandedChapterIds.add(chapter.id);
          }
        });
      },
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: depth == 0 ? 16 : 12,
          vertical: depth == 0 ? 14 : 11,
        ),
        child: Row(
          children: [
            Icon(
              isExpanded
                  ? Icons.folder_open_rounded
                  : Icons.folder_outlined,
              size: 20,
              color: cs.primary,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                chapter.title,
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: ext.surfaceContainer,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                '${chapter.learnedCount}/${chapter.lessonCount > 0 ? chapter.lessonCount : chapter.lessons.length}',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: cs.onSurfaceVariant,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
            const SizedBox(width: 4),
            Icon(
              isExpanded ? Icons.expand_less_rounded : Icons.expand_more_rounded,
              color: cs.onSurfaceVariant,
            ),
          ],
        ),
      ),
    );

    final body = isExpanded
        ? Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final child in chapter.children) ...[
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: _buildChapterCard(context, child, depth: depth + 1),
                  ),
                ],
                for (final lesson in chapter.lessons) ...[
                  const SizedBox(height: 8),
                  _LessonTile(
                    lesson: lesson,
                    onTap: () => _openLesson(lesson),
                    subVideosExpanded:
                        _expandedSubVideoIds.contains(lesson.lessonId),
                    loadingSubVideos:
                        _loadingSubVideoIds.contains(lesson.lessonId),
                    onToggleSubVideos: lesson.hasSubVideo
                        ? () => _toggleSubVideos(lesson)
                        : null,
                  ),
                  if (_expandedSubVideoIds.contains(lesson.lessonId))
                    Padding(
                      padding: const EdgeInsets.only(left: 20, top: 6),
                      child: _loadingSubVideoIds.contains(lesson.lessonId)
                          ? const Padding(
                              padding: EdgeInsets.symmetric(vertical: 8),
                              child: LinearProgressIndicator(minHeight: 2.5),
                            )
                          : (_subVideosByLessonId[lesson.lessonId]?.isEmpty ??
                                  true)
                              ? Padding(
                                  padding: const EdgeInsets.all(8),
                                  child: Text(
                                    '暂无子课节',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: cs.onSurfaceVariant,
                                    ),
                                  ),
                                )
                              : Column(
                                  children: [
                                    for (final sub in _subVideosByLessonId[
                                        lesson.lessonId]!) ...[
                                      Padding(
                                        padding:
                                            const EdgeInsets.only(bottom: 6),
                                        child: _LessonTile(
                                          lesson: sub,
                                          onTap: () => _openLesson(sub),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                    ),
                ],
              ],
            ),
          )
        : const SizedBox.shrink();

    if (depth > 0) {
      return Container(
        decoration: BoxDecoration(
          color: ext.surfacePaper,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: ext.borderSubtle),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [header, body],
        ),
      );
    }

    return QingMeiSectionCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          header,
          if (isExpanded) Divider(color: ext.borderSubtle, height: 1),
          body,
        ],
      ),
    );
  }
}

class _TeacherCapsule extends StatelessWidget {
  const _TeacherCapsule({required this.teacher});
  final CourseTeacherInfo teacher;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ext = context.qmColors;
    return Container(
      padding: const EdgeInsets.fromLTRB(6, 5, 11, 5),
      decoration: BoxDecoration(
        color: ext.surfacePaper,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: ext.borderSubtle),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (teacher.avatarUrl != null && teacher.avatarUrl!.isNotEmpty)
            ClipOval(
              child: CachedNetworkImage(
                imageUrl: teacher.avatarUrl!,
                width: 24,
                height: 24,
                fit: BoxFit.cover,
                errorWidget: (_, _, _) => CircleAvatar(
                  radius: 12,
                  backgroundColor: cs.primaryContainer,
                  child: Text(
                    teacher.name.isNotEmpty ? teacher.name.characters.first : '师',
                    style: TextStyle(fontSize: 11, color: cs.onPrimaryContainer),
                  ),
                ),
              ),
            )
          else
            CircleAvatar(
              radius: 12,
              backgroundColor: cs.primaryContainer,
              child: Text(
                teacher.name.isNotEmpty ? teacher.name.characters.first : '师',
                style: TextStyle(fontSize: 11, color: cs.onPrimaryContainer),
              ),
            ),
          const SizedBox(width: 7),
          Text(
            teacher.title?.isNotEmpty == true
                ? '${teacher.name} · ${teacher.title}'
                : teacher.name,
            style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }
}

class _LessonTile extends StatelessWidget {
  const _LessonTile({
    required this.lesson,
    required this.onTap,
    this.subVideosExpanded = false,
    this.loadingSubVideos = false,
    this.onToggleSubVideos,
  });
  final CourseLessonNode lesson;
  final VoidCallback onTap;
  final bool subVideosExpanded;
  final bool loadingSubVideos;
  final VoidCallback? onToggleSubVideos;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ext = context.qmColors;

    return Material(
      color: ext.surfacePaper,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: ext.borderSubtle),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Icon(
                  lesson.isLearned
                      ? Icons.check_circle_rounded
                      : (lesson.isLive
                          ? Icons.sensors_rounded
                          : Icons.play_circle_outline_rounded),
                  size: 20,
                  color: lesson.isLearned
                      ? ext.success
                      : (lesson.isLive ? cs.tertiary : cs.primary),
                ),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      lesson.title,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 5,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (lesson.studyStatus == 1 && !lesson.isLearned)
                          _SmallBadge(
                            icon: Icons.history_rounded,
                            label: '最近学习',
                            bg: cs.primaryContainer,
                            fg: cs.onPrimaryContainer,
                          ),
                        if (lesson.durationSecs > 0)
                          _SmallBadge(
                            icon: Icons.schedule_rounded,
                            label: lesson.learnedSecs > 0 && !lesson.isLearned
                                ? '${formatDurationSecs(lesson.learnedSecs)} / ${formatDurationSecs(lesson.durationSecs)}'
                                : formatDurationSecs(lesson.durationSecs),
                            bg: ext.surfaceContainer,
                            fg: cs.onSurfaceVariant,
                          ),
                        if (lesson.isLive)
                          _SmallBadge(
                            icon: Icons.live_tv_rounded,
                            label: '直播课',
                            bg: cs.tertiaryContainer,
                            fg: cs.onTertiaryContainer,
                          ),
                        if (lesson.isSubVideo)
                          _SmallBadge(
                            icon: Icons.subdirectory_arrow_right_rounded,
                            label: '子课节',
                            bg: ext.surfaceContainer,
                            fg: cs.primary,
                          ),
                        if (lesson.hasWare)
                          _SmallBadge(
                            icon: Icons.picture_as_pdf_outlined,
                            label: '讲义',
                            bg: ext.surfaceContainer,
                            fg: cs.primary,
                          ),
                        if (lesson.hasExercise)
                          _SmallBadge(
                            icon: Icons.edit_note_rounded,
                            label: '课后练',
                            bg: cs.secondaryContainer,
                            fg: cs.onSecondaryContainer,
                          ),
                        if (lesson.aiKnowledgeCount > 0)
                          _SmallBadge(
                            icon: Icons.auto_awesome_rounded,
                            label: 'AI 重点 ${lesson.aiKnowledgeCount}',
                            bg: cs.primaryContainer,
                            fg: cs.onPrimaryContainer,
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              if (onToggleSubVideos != null) ...[
                const SizedBox(width: 4),
                TextButton.icon(
                  onPressed: loadingSubVideos ? null : onToggleSubVideos,
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  icon: Icon(
                    subVideosExpanded
                        ? Icons.expand_less_rounded
                        : Icons.video_library_outlined,
                    size: 16,
                  ),
                  label: Text(
                    subVideosExpanded ? '收起' : '子视频',
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
              ],
              const SizedBox(width: 4),
              Icon(
                Icons.chevron_right_rounded,
                size: 20,
                color: cs.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SmallBadge extends StatelessWidget {
  const _SmallBadge({
    required this.icon,
    required this.label,
    required this.bg,
    required this.fg,
  });

  final IconData icon;
  final String label;
  final Color bg;
  final Color fg;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(7),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12.5, color: fg),
          const SizedBox(width: 3.5),
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: fg,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}
