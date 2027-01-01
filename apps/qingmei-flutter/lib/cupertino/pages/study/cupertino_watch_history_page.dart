import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/controllers/controllers.dart';
import '../../../core/models/models.dart';
import '../../../core/state/app_providers.dart';
import '../../../core/theme/cupertino_theme.dart';
import '../../../core/theme/qingmei_theme.dart' show QingMeiBreakpoints;
import '../../../core/utils/formatters.dart';
import '../../widgets/cupertino_state_views.dart';
import '../../widgets/cupertino_toast.dart';

/// Pure Apple HIG Watch History page with resume-playback progress indicators.
class CupertinoWatchHistoryPage extends ConsumerStatefulWidget {
  const CupertinoWatchHistoryPage({super.key});

  @override
  ConsumerState<CupertinoWatchHistoryPage> createState() =>
      _CupertinoWatchHistoryPageState();
}

class _CupertinoWatchHistoryPageState
    extends ConsumerState<CupertinoWatchHistoryPage> {
  final PaginatedListController<WatchHistoryItem> _listCtrl =
      PaginatedListController<WatchHistoryItem>();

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
    await _listCtrl.load(
      reset: reset,
      fetcher: (next) => ref
          .read(qingMeiApiProvider)
          .studyWatchHistory(pageNum: next, pageSize: 20),
      onLoadMoreError: (e) {
        if (mounted) showCupertinoToast(context, '加载更多失败：$e', isError: true);
      },
    );
  }

  void _openLesson(WatchHistoryItem item) {
    final cid = Uri.encodeComponent(item.courseId);
    final lid = Uri.encodeComponent(item.lessonId);
    final params = <String, String>{
      'courseId': item.courseId,
      'title': item.lessonTitle,
      if (item.specId != null && item.specId!.isNotEmpty)
        'specId': item.specId!,
      if (item.lastPlayPosition > 0) 'startPos': '${item.lastPlayPosition}',
    };
    context.push('/course/$cid/lesson/$lid?${Uri(queryParameters: params).query}');
  }

  @override
  Widget build(BuildContext context) {
    final p = context.qmCupertino;
    final width = MediaQuery.sizeOf(context).width;
    final isPhone = QingMeiBreakpoints.isPhone(width);
    final padH = isPhone ? 16.0 : 28.0;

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
                      const CupertinoPageHeader(
                        title: '观看历史',
                        subtitle: '断点续播与最近学习足迹',
                        leadingIcon: CupertinoIcons.clock_fill,
                      ),
                      const SizedBox(height: 16),
                    ],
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
                  icon: CupertinoIcons.clock,
                  title: '暂无观看记录',
                ),
              )
            else
              SliverPadding(
                padding: EdgeInsets.fromLTRB(padH, 0, padH, 32),
                sliver: SliverList.builder(
                  itemCount: state.items.length + (state.hasMore ? 1 : 0),
                  itemBuilder: (ctx, i) {
                    if (i == state.items.length) {
                      return Padding(
                        padding: const EdgeInsets.only(top: 10),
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
                      );
                    }
                    final item = state.items[i];
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: CupertinoGroupedCard(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 12,
                        ),
                        onTap: () => _openLesson(item),
                        child: Row(
                          children: [
                            Icon(
                              CupertinoIcons.play_circle_fill,
                              size: 22,
                              color: p.accent,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    item.lessonTitle,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 14.5,
                                      fontWeight: FontWeight.w500,
                                      color: p.label,
                                      decoration: TextDecoration.none,
                                    ),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    '${item.courseTitle} · ${formatDurationSecs(item.lastPlayPosition)}/${formatDurationSecs(item.durationSecs)}'
                                    '${item.watchedAt.isNotEmpty ? ' · ${formatTimestamp(item.watchedAt)}' : ''}',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: p.secondaryLabel,
                                      decoration: TextDecoration.none,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            const CupertinoListTileChevron(),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
          ],
        );
      },
    );
  }
}
