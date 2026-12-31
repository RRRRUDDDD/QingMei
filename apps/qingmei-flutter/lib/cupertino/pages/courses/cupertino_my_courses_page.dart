import 'package:cached_network_image/cached_network_image.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/models/models.dart';
import '../../../core/state/app_providers.dart';
import '../../../core/theme/cupertino_theme.dart';
import '../../../core/theme/qingmei_theme.dart' show QingMeiBreakpoints;
import '../../widgets/cupertino_state_views.dart';

/// Pure Apple HIG My Courses & Open Classes page built with `cupertino_ui`.
class CupertinoMyCoursesPage extends ConsumerStatefulWidget {
  const CupertinoMyCoursesPage({super.key});

  @override
  ConsumerState<CupertinoMyCoursesPage> createState() =>
      _CupertinoMyCoursesPageState();
}

class _CupertinoMyCoursesPageState
    extends ConsumerState<CupertinoMyCoursesPage> {
  BusinessType? _loadedBiz;
  CourseFilterTab _tab = CourseFilterTab.all;
  bool _loading = true;
  bool _loadingMore = false;
  Object? _error;
  final List<CourseSummary> _courses = [];
  int _pageNum = 1;
  bool _hasMore = false;

  @override
  void initState() {
    super.initState();
    Future.microtask(() => _load(reset: true));
  }

  Future<void> _load({required bool reset}) async {
    final biz = ref.read(activeBusinessTypeProvider);
    _loadedBiz = biz;
    if (reset) {
      if (mounted) {
        setState(() {
          _loading = true;
          _error = null;
          _pageNum = 1;
        });
      }
    } else {
      if (_loadingMore || !_hasMore) return;
      setState(() => _loadingMore = true);
    }

    try {
      final api = ref.read(qingMeiApiProvider);
      final nextPage = reset ? 1 : _pageNum + 1;
      final PageResult<CourseSummary> res;
      if (_tab == CourseFilterTab.open) {
        res = await api.courseOpenList(
          OpenCourseQuery(
            businessType: biz,
            pageNum: nextPage,
            pageSize: 20,
          ),
        );
      } else {
        res = await api.courseMyList(
          biz,
          _tab,
          pageNum: nextPage,
          pageSize: 20,
        );
      }
      if (!mounted) return;
      setState(() {
        if (reset) _courses.clear();
        _courses.addAll(res.records);
        _pageNum = nextPage;
        _hasMore = res.hasMore;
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
    final pkg = Uri.encodeComponent(
      c.packageId.isNotEmpty ? c.packageId : c.courseId,
    );
    final params = <String, String>{
      'title': c.title,
      if (c.specId != null && c.specId!.isNotEmpty) 'skuId': c.specId!,
    };
    context.push('/course/$pkg?${Uri(queryParameters: params).query}');
  }

  @override
  Widget build(BuildContext context) {
    final biz = ref.watch(activeBusinessTypeProvider);
    if (_loadedBiz != null && _loadedBiz != biz) {
      Future.microtask(() => _load(reset: true));
    }

    final p = context.qmCupertino;
    final width = MediaQuery.sizeOf(context).width;
    final isPhone = QingMeiBreakpoints.isPhone(width);
    final padH = isPhone ? 16.0 : 28.0;

    return CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        CupertinoSliverRefreshControl(onRefresh: () => _load(reset: true)),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(padH, isPhone ? 12 : 22, padH, 32),
          sliver: SliverList(
            delegate: SliverChildListDelegate([
              if (!isPhone) ...[
                CupertinoPageHeader(
                  title: '我的课程',
                  subtitle: '${biz.displayName}系统班与免费公开课',
                  leadingIcon: CupertinoIcons.play_circle_fill,
                  actions: [
                    CupertinoButton.tinted(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 7,
                      ),
                      minimumSize: Size.zero,
                      onPressed: () => context.go('/watch-history'),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(CupertinoIcons.clock, size: 15),
                          SizedBox(width: 5),
                          Text('观看历史', style: TextStyle(fontSize: 13)),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
              ],
              CupertinoSlidingSegmentedControl<CourseFilterTab>(
                groupValue: _tab,
                children: const {
                  CourseFilterTab.all: Padding(
                    padding: EdgeInsets.symmetric(vertical: 6),
                    child: Text('全部', style: TextStyle(fontSize: 13)),
                  ),
                  CourseFilterTab.active: Padding(
                    padding: EdgeInsets.symmetric(vertical: 6),
                    child: Text('学习中', style: TextStyle(fontSize: 13)),
                  ),
                  CourseFilterTab.expired: Padding(
                    padding: EdgeInsets.symmetric(vertical: 6),
                    child: Text('已过期', style: TextStyle(fontSize: 13)),
                  ),
                  CourseFilterTab.open: Padding(
                    padding: EdgeInsets.symmetric(vertical: 6),
                    child: Text('公开课', style: TextStyle(fontSize: 13)),
                  ),
                },
                onValueChanged: (t) {
                  if (t == null || t == _tab) return;
                  HapticFeedback.selectionClick();
                  setState(() => _tab = t);
                  _load(reset: true);
                },
              ),
              const SizedBox(height: 16),
              if (_loading)
                const CupertinoLoadingView()
              else if (_error != null)
                CupertinoErrorView(
                  error: _error!,
                  onRetry: () => _load(reset: true),
                )
              else if (_courses.isEmpty)
                const CupertinoEmptyView(
                  icon: CupertinoIcons.play_rectangle,
                  title: '暂无课程',
                  subtitle: '切换课程分组或考试类型查看其他课程',
                )
              else ...[
                LayoutBuilder(
                  builder: (ctx, constraints) {
                    final cols = constraints.maxWidth >= 960
                        ? 3
                        : (constraints.maxWidth >= 560 ? 2 : 1);
                    const gap = 12.0;
                    final w = (constraints.maxWidth - gap * (cols - 1)) / cols;
                    return Wrap(
                      spacing: gap,
                      runSpacing: gap,
                      children: [
                        for (final c in _courses)
                          SizedBox(
                            width: w,
                            child: _buildCourseCard(c, p),
                          ),
                      ],
                    );
                  },
                ),
                if (_hasMore) ...[
                  const SizedBox(height: 16),
                  Center(
                    child: CupertinoButton.tinted(
                      onPressed:
                          _loadingMore ? null : () => _load(reset: false),
                      child: _loadingMore
                          ? const CupertinoActivityIndicator(radius: 8)
                          : const Text('加载更多', style: TextStyle(fontSize: 13.5)),
                    ),
                  ),
                ],
              ],
            ]),
          ),
        ),
      ],
    );
  }

  Widget _buildCourseCard(CourseSummary c, QingMeiCupertinoPalette p) {
    final pct = (c.progressPercent / 100).clamp(0.0, 1.0);
    return CupertinoGroupedCard(
      padding: EdgeInsets.zero,
      onTap: () => _openCourse(c),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ClipRRect(
            borderRadius: const BorderRadius.vertical(
              top: Radius.circular(QingMeiCupertinoMetrics.cardRadius),
            ),
            child: AspectRatio(
              aspectRatio: 16 / 9,
              child: c.coverUrl?.isNotEmpty == true
                  ? CachedNetworkImage(
                      imageUrl: c.coverUrl!,
                      fit: BoxFit.cover,
                      errorWidget: (_, _, _) => _coverPlaceholder(p),
                    )
                  : _coverPlaceholder(p),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(13),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  c.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: p.label,
                    decoration: TextDecoration.none,
                  ),
                ),
                if (c.teacherNames.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    c.teacherNames.join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: p.secondaryLabel,
                      decoration: TextDecoration.none,
                    ),
                  ),
                ],
                const SizedBox(height: 10),
                Row(
                  children: [
                    Text(
                      '${c.learnedLessons}/${c.totalLessons} 讲',
                      style: TextStyle(
                        fontSize: 12,
                        color: p.secondaryLabel,
                        fontFeatures: const [FontFeature.tabularFigures()],
                        decoration: TextDecoration.none,
                      ),
                    ),
                    const Spacer(),
                    Text(
                      '${c.progressPercent.toStringAsFixed(0)}%',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: c.isExpired ? p.secondaryLabel : p.accent,
                        fontFeatures: const [FontFeature.tabularFigures()],
                        decoration: TextDecoration.none,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 5),
                ClipRRect(
                  borderRadius: BorderRadius.circular(99),
                  child: SizedBox(
                    height: 4,
                    child: Stack(
                      children: [
                        Container(color: p.tertiaryFill),
                        FractionallySizedBox(
                          widthFactor: pct,
                          child: Container(
                            color: c.isExpired ? p.secondaryLabel : p.accent,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _coverPlaceholder(QingMeiCupertinoPalette p) {
    return Container(
      color: p.tertiaryFill,
      alignment: Alignment.center,
      child: Icon(
        CupertinoIcons.play_rectangle_fill,
        size: 36,
        color: p.tertiaryLabel,
      ),
    );
  }
}
