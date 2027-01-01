import 'package:cached_network_image/cached_network_image.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/controllers/controllers.dart';
import '../../../core/models/models.dart';
import '../../../core/state/app_providers.dart';
import '../../../core/theme/cupertino_theme.dart';
import '../../../core/theme/qingmei_theme.dart' show QingMeiBreakpoints;
import '../../widgets/cupertino_state_views.dart';
import '../../widgets/cupertino_toast.dart';

/// Pure Apple HIG My Courses & Open Classes page built with `cupertino_ui`.
class CupertinoMyCoursesPage extends ConsumerStatefulWidget {
  const CupertinoMyCoursesPage({super.key});

  @override
  ConsumerState<CupertinoMyCoursesPage> createState() =>
      _CupertinoMyCoursesPageState();
}

class _CupertinoMyCoursesPageState
    extends ConsumerState<CupertinoMyCoursesPage> {
  final PaginatedListController<CourseSummary> _listCtrl =
      PaginatedListController<CourseSummary>();
  CourseFilterTab _tab = CourseFilterTab.all;

  @override
  void initState() {
    super.initState();
    Future.microtask(() => _load(reset: true));
  }

  @override
  void dispose() {
    _listCtrl.dispose();
    super.dispose();
  }

  Future<void> _load({required bool reset}) async {
    final biz = ref.read(activeBusinessTypeProvider);
    final tab = _tab;
    final api = ref.read(qingMeiApiProvider);
    await _listCtrl.load(
      reset: reset,
      fetcher: (nextPage) {
        if (tab == CourseFilterTab.open) {
          return api.courseOpenList(
            OpenCourseQuery(
              businessType: biz,
              pageNum: nextPage,
              pageSize: 20,
            ),
          );
        }
        return api.courseMyList(
          biz,
          tab,
          pageNum: nextPage,
          pageSize: 20,
        );
      },
      onLoadMoreError: (e) {
        if (mounted) showCupertinoToast(context, '加载更多失败：$e', isError: true);
      },
    );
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
    ref.listen<BusinessType>(activeBusinessTypeProvider, (prev, next) {
      if (prev != null && prev != next) {
        _load(reset: true);
      }
    });
    final biz = ref.watch(activeBusinessTypeProvider);
    final p = context.qmCupertino;
    final width = MediaQuery.sizeOf(context).width;
    final isPhone = QingMeiBreakpoints.isPhone(width);
    final padH = isPhone ? 16.0 : 28.0;
    final contentWidth = width - padH * 2;
    final cols = contentWidth >= 960 ? 3 : (contentWidth >= 560 ? 2 : 1);

    return ListenableBuilder(
      listenable: _listCtrl,
      builder: (context, _) {
        final state = _listCtrl.state;
        return CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            CupertinoSliverRefreshControl(onRefresh: () => _load(reset: true)),
            SliverPadding(
              padding: EdgeInsets.fromLTRB(padH, isPhone ? 12 : 22, padH, 0),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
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
                  ],
                ),
              ),
            ),
            if (state.loading)
              const SliverFillRemaining(
                hasScrollBody: false,
                child: CupertinoLoadingView(),
              )
            else if (state.error != null)
              SliverFillRemaining(
                hasScrollBody: false,
                child: CupertinoErrorView(
                  error: state.error!,
                  onRetry: () => _load(reset: true),
                ),
              )
            else if (state.items.isEmpty)
              const SliverFillRemaining(
                hasScrollBody: false,
                child: CupertinoEmptyView(
                  icon: CupertinoIcons.play_rectangle,
                  title: '暂无课程',
                  subtitle: '切换课程分组或考试类型查看其他课程',
                ),
              )
            else ...[
              SliverPadding(
                padding: EdgeInsets.symmetric(horizontal: padH),
                sliver: cols == 1
                    ? SliverList.builder(
                        itemCount: state.items.length,
                        itemBuilder: (ctx, i) => Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: _buildCourseCard(state.items[i], p),
                        ),
                      )
                    : SliverGrid.builder(
                        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: cols,
                          mainAxisSpacing: 12,
                          crossAxisSpacing: 12,
                          childAspectRatio: 0.92,
                        ),
                        itemCount: state.items.length,
                        itemBuilder: (ctx, i) =>
                            _buildCourseCard(state.items[i], p),
                      ),
              ),
              if (state.hasMore)
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(0, 16, 0, 32),
                  sliver: SliverToBoxAdapter(
                    child: Center(
                      child: CupertinoButton.tinted(
                        onPressed: state.loadingMore
                            ? null
                            : () => _load(reset: false),
                        child: state.loadingMore
                            ? const CupertinoActivityIndicator(radius: 8)
                            : const Text('加载更多',
                                style: TextStyle(fontSize: 13.5)),
                      ),
                    ),
                  ),
                )
              else
                const SliverToBoxAdapter(child: SizedBox(height: 32)),
            ],
          ],
        );
      },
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
