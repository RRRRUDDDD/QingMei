import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/models/models.dart';
import '../../../core/state/app_providers.dart';
import '../../../core/theme/cupertino_theme.dart';
import '../../../core/theme/qingmei_theme.dart' show QingMeiBreakpoints;
import '../../../core/utils/formatters.dart';
import '../../widgets/cupertino_state_views.dart';

/// Pure Apple HIG Watch History page with resume-playback progress indicators.
class CupertinoWatchHistoryPage extends ConsumerStatefulWidget {
  const CupertinoWatchHistoryPage({super.key});

  @override
  ConsumerState<CupertinoWatchHistoryPage> createState() =>
      _CupertinoWatchHistoryPageState();
}

class _CupertinoWatchHistoryPageState
    extends ConsumerState<CupertinoWatchHistoryPage> {
  final List<WatchHistoryItem> _items = [];
  bool _loading = true;
  Object? _error;
  int _pageNum = 1;
  bool _hasMore = false;

  @override
  void initState() {
    super.initState();
    Future.microtask(() => _load(reset: true));
  }

  Future<void> _load({required bool reset}) async {
    if (reset) {
      setState(() {
        _loading = true;
        _error = null;
        _pageNum = 1;
      });
    }
    try {
      final next = reset ? 1 : _pageNum + 1;
      final res = await ref
          .read(qingMeiApiProvider)
          .studyWatchHistory(pageNum: next, pageSize: 20);
      if (!mounted) return;
      setState(() {
        if (reset) _items.clear();
        _items.addAll(res.records);
        _pageNum = next;
        _hasMore = res.hasMore;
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

  @override
  Widget build(BuildContext context) {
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
                const CupertinoPageHeader(
                  title: '观看历史',
                  subtitle: '断点续播与最近学习足迹',
                  leadingIcon: CupertinoIcons.clock_fill,
                ),
                const SizedBox(height: 16),
              ],
              if (_loading)
                const CupertinoLoadingView()
              else if (_error != null)
                CupertinoErrorView(
                  error: _error!,
                  onRetry: () => _load(reset: true),
                )
              else if (_items.isEmpty)
                const CupertinoEmptyView(
                  icon: CupertinoIcons.clock,
                  title: '暂无观看记录',
                )
              else ...[
                CupertinoListSection.insetGrouped(
                  margin: EdgeInsets.zero,
                  backgroundColor: CupertinoColors.transparent,
                  children: [
                    for (final item in _items)
                      CupertinoListTile.notched(
                        leading: Icon(
                          CupertinoIcons.play_circle_fill,
                          size: 22,
                          color: p.accent,
                        ),
                        title: Text(
                          item.lessonTitle,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 14.5),
                        ),
                        subtitle: Text(
                          '${item.courseTitle} · ${formatDurationSecs(item.lastPlayPosition)}/${formatDurationSecs(item.durationSecs)}'
                          '${item.watchedAt.isNotEmpty ? ' · ${formatTimestamp(item.watchedAt)}' : ''}',
                        ),
                        trailing: const CupertinoListTileChevron(),
                        onTap: () => context.push(
                          '/course/${Uri.encodeComponent(item.courseId)}/lesson/${Uri.encodeComponent(item.lessonId)}?title=${Uri.encodeComponent(item.lessonTitle)}',
                        ),
                      ),
                  ],
                ),
                if (_hasMore) ...[
                  const SizedBox(height: 14),
                  Center(
                    child: CupertinoButton.tinted(
                      onPressed: () => _load(reset: false),
                      child: const Text('加载更多', style: TextStyle(fontSize: 13.5)),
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
}
