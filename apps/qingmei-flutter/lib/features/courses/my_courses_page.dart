import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/models/models.dart';
import '../../core/state/app_providers.dart';
import '../../core/theme/qingmei_theme.dart';
import '../../widgets/state_views.dart';

/// My Courses & Open Courses page with adaptive 1/2/3-column grid layout.
class MyCoursesPage extends ConsumerStatefulWidget {
  const MyCoursesPage({super.key});

  @override
  ConsumerState<MyCoursesPage> createState() => _MyCoursesPageState();
}

class _MyCoursesPageState extends ConsumerState<MyCoursesPage> {
  CourseFilterTab _tab = CourseFilterTab.all;
  BusinessType? _loadedBiz;

  List<CourseProductType> _myTypes = const [];
  String? _selectedProductType;
  OpenCourseFilterOptions? _openFilters;
  String? _selectedOpenCategoryId;
  String? _selectedOpenTeacherId;

  final List<CourseSummary> _courses = [];
  int _pageNum = 1;
  int _total = 0;
  bool _hasMore = false;
  bool _loading = true;
  bool _loadingMore = false;
  Object? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _loadFilterMeta();
        _loadCourses(reset: true);
      }
    });
  }

  Future<void> _loadFilterMeta() async {
    final biz = ref.read(activeBusinessTypeProvider);
    final api = ref.read(qingMeiApiProvider);
    try {
      final types = await api.courseMyTypes(biz);
      if (mounted) {
        setState(() => _myTypes = types);
      }
    } catch (_) {}
    try {
      final filters = await api.courseOpenFilters(biz);
      if (mounted) {
        setState(() => _openFilters = filters);
      }
    } catch (_) {}
  }

  Future<void> _loadCourses({bool reset = true}) async {
    final biz = ref.read(activeBusinessTypeProvider);
    _loadedBiz = biz;

    if (reset) {
      setState(() {
        _pageNum = 1;
        _loading = true;
        _error = null;
        _courses.clear();
      });
    } else {
      if (_loadingMore || !_hasMore) return;
      setState(() => _loadingMore = true);
    }

    try {
      final api = ref.read(qingMeiApiProvider);
      final nextPage = reset ? 1 : _pageNum + 1;
      final PageResult<CourseSummary> page = _tab == CourseFilterTab.open
          ? await api.courseOpenList(
              OpenCourseQuery(
                businessType: biz,
                categoryId: _selectedOpenCategoryId,
                teacherId: _selectedOpenTeacherId,
                pageNum: nextPage,
                pageSize: 20,
              ),
            )
          : await api.courseMyList(
              biz,
              _tab,
              productTypeId: _selectedProductType,
              pageNum: nextPage,
              pageSize: 20,
            );
      if (!mounted) return;
      setState(() {
        _pageNum = page.pageNum;
        _total = page.total;
        _hasMore = page.hasMore;
        _courses.addAll(page.records);
        _loading = false;
        _loadingMore = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e;
        _loading = false;
        _loadingMore = false;
      });
    }
  }

  void _openCourse(CourseSummary c) {
    final encodedPkg = Uri.encodeComponent(c.packageId.isNotEmpty ? c.packageId : c.courseId);
    final params = <String, String>{
      'title': c.title,
      if (c.specId != null && c.specId!.isNotEmpty) 'skuId': c.specId!,
    };
    context.push('/course/$encodedPkg?${Uri(queryParameters: params).query}');
  }

  @override
  Widget build(BuildContext context) {
    final biz = ref.watch(activeBusinessTypeProvider);
    if (_loadedBiz != null && _loadedBiz != biz && !_loading) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          setState(() {
            _selectedProductType = null;
            _selectedOpenCategoryId = null;
            _selectedOpenTeacherId = null;
          });
          _loadFilterMeta();
          _loadCourses(reset: true);
        }
      });
    }

    final width = MediaQuery.sizeOf(context).width;
    final isPhone = QingMeiBreakpoints.isPhone(width);
    final padH = isPhone ? 14.0 : 24.0;

    return RefreshIndicator(
      onRefresh: () => _loadCourses(reset: true),
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverPadding(
            padding: EdgeInsets.fromLTRB(padH, 20, padH, 16),
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  QingMeiPageHeader(
                    title: '我的课程',
                    subtitle: _total > 0 ? '共 $_total 门' : null,
                    icon: Icons.play_circle_rounded,
                    actions: [
                      OutlinedButton.icon(
                        onPressed: () => context.go('/watch-history'),
                        icon: const Icon(Icons.history_rounded, size: 17),
                        label: const Text('观看历史'),
                      ),
                      IconButton.outlined(
                        tooltip: '刷新',
                        onPressed: _loading ? null : () => _loadCourses(reset: true),
                        icon: const Icon(Icons.refresh_rounded, size: 19),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  // Filter tabs responsive to 360dp width
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (final tab in CourseFilterTab.values) ...[
                          ChoiceChip(
                            selected: _tab == tab,
                            showCheckmark: false,
                            avatar: Icon(
                              _tabIcon(tab),
                              size: 16,
                            ),
                            label: Text(tab.label),
                            onSelected: (_) {
                              if (_tab != tab) {
                                setState(() => _tab = tab);
                                _loadCourses(reset: true);
                              }
                            },
                          ),
                          const SizedBox(width: 8),
                        ],
                      ],
                    ),
                  ),
                  if (_tab != CourseFilterTab.open && _myTypes.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          ChoiceChip(
                            label: const Text('全部分类'),
                            selected: _selectedProductType == null,
                            onSelected: (_) {
                              if (_selectedProductType != null) {
                                setState(() => _selectedProductType = null);
                                _loadCourses(reset: true);
                              }
                            },
                          ),
                          const SizedBox(width: 8),
                          for (final t in _myTypes) ...[
                            ChoiceChip(
                              label: Text(t.name),
                              selected: _selectedProductType == t.id,
                              onSelected: (_) {
                                if (_selectedProductType != t.id) {
                                  setState(() => _selectedProductType = t.id);
                                  _loadCourses(reset: true);
                                }
                              },
                            ),
                            const SizedBox(width: 8),
                          ],
                        ],
                      ),
                    ),
                  ],
                  if (_tab == CourseFilterTab.open &&
                      _openFilters != null &&
                      (_openFilters!.categories.isNotEmpty ||
                          _openFilters!.teachers.isNotEmpty)) ...[
                    const SizedBox(height: 10),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          ChoiceChip(
                            label: const Text('全部专题'),
                            selected: _selectedOpenCategoryId == null,
                            onSelected: (_) {
                              if (_selectedOpenCategoryId != null) {
                                setState(
                                    () => _selectedOpenCategoryId = null);
                                _loadCourses(reset: true);
                              }
                            },
                          ),
                          const SizedBox(width: 8),
                          for (final c in _openFilters!.categories) ...[
                            ChoiceChip(
                              label: Text(c.name),
                              selected: _selectedOpenCategoryId == c.id,
                              onSelected: (_) {
                                if (_selectedOpenCategoryId != c.id) {
                                  setState(
                                      () => _selectedOpenCategoryId = c.id);
                                  _loadCourses(reset: true);
                                }
                              },
                            ),
                            const SizedBox(width: 8),
                          ],
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          if (_loading)
            const SliverFillRemaining(
              hasScrollBody: false,
              child: QingMeiLoadingView(message: '加载中...'),
            )
          else if (_error != null && _courses.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: QingMeiErrorView(
                error: _error!,
                onRetry: () => _loadCourses(reset: true),
              ),
            )
          else if (_courses.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: QingMeiEmptyView(
                icon: Icons.ondemand_video_rounded,
                title: '暂无课程',
                action: _tab != CourseFilterTab.open
                    ? FilledButton.tonalIcon(
                        onPressed: () {
                          setState(() => _tab = CourseFilterTab.open);
                          _loadCourses(reset: true);
                        },
                        icon: const Icon(Icons.explore_outlined, size: 18),
                        label: const Text('看公开课'),
                      )
                    : null,
              ),
            )
          else
            SliverPadding(
              padding: EdgeInsets.fromLTRB(padH, 0, padH, 28),
              sliver: SliverToBoxAdapter(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final w = constraints.maxWidth;
                    final cols = QingMeiBreakpoints.isDesktop(width) || w >= 980
                        ? 3
                        : (QingMeiBreakpoints.isPhone(width) || w < 560 ? 1 : 2);
                    const spacing = 14.0;
                    final rows = <Widget>[];
                    for (int i = 0; i < _courses.length; i += cols) {
                      final slice = _courses.sublist(
                        i,
                        (i + cols).clamp(0, _courses.length),
                      );
                      rows.add(
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            for (int c = 0; c < cols; c++) ...[
                              if (c > 0) const SizedBox(width: spacing),
                              Expanded(
                                child: c < slice.length
                                    ? _CourseGridCard(
                                        course: slice[c],
                                        onTap: () => _openCourse(slice[c]),
                                      )
                                    : const SizedBox.shrink(),
                              ),
                            ],
                          ],
                        ),
                      );
                      if (i + cols < _courses.length) {
                        rows.add(const SizedBox(height: spacing));
                      }
                    }

                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        ...rows,
                        if (_hasMore) ...[
                          const SizedBox(height: 18),
                          Center(
                            child: OutlinedButton.icon(
                              onPressed: _loadingMore
                                  ? null
                                  : () => _loadCourses(reset: false),
                              icon: _loadingMore
                                  ? const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(strokeWidth: 2),
                                    )
                                  : const Icon(Icons.expand_more_rounded, size: 19),
                              label: Text(_loadingMore ? '加载中...' : '加载更多'),
                            ),
                          ),
                        ],
                      ],
                    );
                  },
                ),
              ),
            ),
        ],
      ),
    );
  }

  IconData _tabIcon(CourseFilterTab tab) {
    switch (tab) {
      case CourseFilterTab.all:
        return Icons.apps_rounded;
      case CourseFilterTab.active:
        return Icons.play_arrow_rounded;
      case CourseFilterTab.expired:
        return Icons.history_toggle_off_rounded;
      case CourseFilterTab.open:
        return Icons.school_outlined;
    }
  }
}

class _CourseGridCard extends StatelessWidget {
  const _CourseGridCard({
    required this.course,
    required this.onTap,
  });

  final CourseSummary course;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ext = context.qmColors;
    final computedProgress = course.totalLessons > 0
        ? (course.learnedLessons / course.totalLessons).clamp(0.0, 1.0)
        : (course.progressPercent / 100.0).clamp(0.0, 1.0);
    final percentInt = (computedProgress * 100).round();

    return QingMeiSectionCard(
      padding: EdgeInsets.zero,
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Cover image with status badges
          ClipRRect(
            borderRadius: const BorderRadius.vertical(top: Radius.circular(19)),
            child: AspectRatio(
              aspectRatio: 16 / 9,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (course.coverUrl != null && course.coverUrl!.isNotEmpty)
                    CachedNetworkImage(
                      imageUrl: course.coverUrl!,
                      fit: BoxFit.cover,
                      placeholder: (_, _) => _CoverPlaceholder(cs: cs),
                      errorWidget: (_, _, _) => _CoverPlaceholder(cs: cs),
                    )
                  else
                    _CoverPlaceholder(cs: cs),
                  Positioned(
                    top: 10,
                    left: 10,
                    child: Wrap(
                      spacing: 6,
                      children: [
                        if (course.isOpenCourse)
                          _OverlayPill(
                            label: '公开课',
                            bg: cs.primary,
                            fg: cs.onPrimary,
                          ),
                        if (course.isExpired)
                          _OverlayPill(
                            label: '已过期',
                            bg: cs.error,
                            fg: cs.onError,
                          ),
                        if (!course.isOpenCourse &&
                            !course.isExpired &&
                            course.categoryName != null &&
                            course.categoryName!.isNotEmpty)
                          _OverlayPill(
                            label: course.categoryName!,
                            bg: Colors.black.withValues(alpha: 0.62),
                            fg: Colors.white,
                          ),
                      ],
                    ),
                  ),
                  if (course.totalLessons > 0)
                    Positioned(
                      right: 10,
                      bottom: 10,
                      child: _OverlayPill(
                        label: '$percentInt%',
                        bg: Colors.black.withValues(alpha: 0.68),
                        fg: Colors.white,
                      ),
                    ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  course.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        height: 1.35,
                      ),
                ),
                if (course.teacherNames.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final teacher in course.teacherNames.take(3))
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: ext.surfaceContainer,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.person_outline_rounded,
                                size: 13,
                                color: cs.primary,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                teacher,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: cs.onSurfaceVariant,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: 12),
                Row(
                  children: [
                    Text(
                      '已学 ${course.learnedLessons} / ${course.totalLessons} 讲',
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                            color: cs.onSurfaceVariant,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                    ),
                    const Spacer(),
                    if (course.expireDate != null && course.expireDate!.isNotEmpty)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(
                          color: course.isExpired
                              ? cs.errorContainer
                              : ext.surfaceContainer,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          course.isExpired
                              ? '已过期 ${course.expireDate}'
                              : '有效期至 ${course.expireDate}',
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w600,
                            color: course.isExpired
                                ? cs.error
                                : cs.onSurfaceVariant,
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 6),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: computedProgress,
                    minHeight: 5,
                    backgroundColor: ext.surfaceContainerHigh,
                  ),
                ),
                if (course.lastLessonTitle != null &&
                    course.lastLessonTitle!.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Icon(
                        Icons.play_lesson_outlined,
                        size: 14,
                        color: cs.primary,
                      ),
                      const SizedBox(width: 5),
                      Expanded(
                        child: Text(
                          '上次学到：${course.lastLessonTitle}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _CoverPlaceholder extends StatelessWidget {
  const _CoverPlaceholder({required this.cs});
  final ColorScheme cs;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            cs.primaryContainer,
            cs.secondaryContainer,
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Center(
        child: Icon(
          Icons.play_circle_outline_rounded,
          size: 40,
          color: cs.onPrimaryContainer.withValues(alpha: 0.7),
        ),
      ),
    );
  }
}

class _OverlayPill extends StatelessWidget {
  const _OverlayPill({
    required this.label,
    required this.bg,
    required this.fg,
  });

  final String label;
  final Color bg;
  final Color fg;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: fg,
        ),
      ),
    );
  }
}
