import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/controllers/controllers.dart';
import '../../core/models/models.dart';
import '../../core/state/app_providers.dart';
import '../../core/theme/qingmei_theme.dart';
import '../../core/utils/formatters.dart';
import '../../widgets/state_views.dart';

/// Watch history page with pagination and one-tap resume playback ("断点续播").
class WatchHistoryPage extends ConsumerStatefulWidget {
  const WatchHistoryPage({super.key});

  @override
  ConsumerState<WatchHistoryPage> createState() => _WatchHistoryPageState();
}

class _WatchHistoryPageState extends ConsumerState<WatchHistoryPage> {
  final RequestGenerationGuard _requestGuard = RequestGenerationGuard();
  final List<WatchHistoryItem> _items = [];
  int _pageNum = 1;
  int _total = 0;
  bool _hasMore = false;
  bool _loading = true;
  bool _loadingMore = false;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _loadHistory(reset: true);
  }

  Future<void> _loadHistory({bool reset = true}) async {
    final int token;
    if (reset) {
      token = _requestGuard.next();
      setState(() {
        _pageNum = 1;
        _loading = true;
        _loadingMore = false;
        _error = null;
        _items.clear();
      });
    } else {
      if (_loading || _loadingMore || !_hasMore) return;
      token = _requestGuard.current;
      setState(() => _loadingMore = true);
    }

    try {
      final nextPage = reset ? 1 : _pageNum + 1;
      final page = await ref.read(qingMeiApiProvider).studyWatchHistory(
            pageNum: nextPage,
            pageSize: 20,
          );
      if (!mounted || !_requestGuard.isCurrent(token)) return;
      setState(() {
        _pageNum = page.pageNum;
        _total = page.total;
        _hasMore = page.hasMore;
        _items.addAll(page.records);
        _loading = false;
        _loadingMore = false;
      });
    } catch (e) {
      if (!mounted || !_requestGuard.isCurrent(token)) return;
      setState(() {
        _error = e;
        _loading = false;
        _loadingMore = false;
      });
    }
  }

  void _resumeLesson(WatchHistoryItem item) {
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
    final width = MediaQuery.sizeOf(context).width;
    final isPhone = QingMeiBreakpoints.isPhone(width);
    final padH = isPhone ? 14.0 : 24.0;

    return RefreshIndicator(
      onRefresh: () => _loadHistory(reset: true),
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverPadding(
            padding: EdgeInsets.fromLTRB(padH, 20, padH, 16),
            sliver: SliverToBoxAdapter(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 980),
                  child: QingMeiPageHeader(
                    title: '观看历史',
                    subtitle: _total > 0 ? '共 $_total 条' : null,
                    icon: Icons.history_rounded,
                    actions: [
                      OutlinedButton.icon(
                        onPressed: () => context.go('/courses'),
                        icon: const Icon(Icons.play_circle_outline_rounded, size: 17),
                        label: const Text('全部课程'),
                      ),
                      IconButton.outlined(
                        tooltip: '刷新',
                        onPressed: _loading ? null : () => _loadHistory(reset: true),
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
          else if (_error != null && _items.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: QingMeiErrorView(
                error: _error!,
                onRetry: () => _loadHistory(reset: true),
              ),
            )
          else if (_items.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: QingMeiEmptyView(
                icon: Icons.history_toggle_off_rounded,
                title: '暂无观看记录',
                action: FilledButton.tonalIcon(
                  onPressed: () => context.go('/courses'),
                  icon: const Icon(Icons.play_circle_outline_rounded, size: 18),
                  label: const Text('查看课程'),
                ),
              ),
            )
          else
            SliverPadding(
              padding: EdgeInsets.fromLTRB(padH, 0, padH, 28),
              sliver: SliverList.separated(
                itemCount: _items.length + (_hasMore ? 1 : 0),
                separatorBuilder: (_, _) => const SizedBox(height: 12),
                itemBuilder: (context, index) {
                  if (index == _items.length) {
                    return Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Center(
                        child: OutlinedButton.icon(
                          onPressed: _loadingMore
                              ? null
                              : () => _loadHistory(reset: false),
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
                    );
                  }
                  final item = _items[index];
                  return Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 980),
                      child: _WatchHistoryCard(
                        item: item,
                        isPhone: isPhone,
                        onResume: () => _resumeLesson(item),
                      ),
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

class _WatchHistoryCard extends StatelessWidget {
  const _WatchHistoryCard({
    required this.item,
    required this.isPhone,
    required this.onResume,
  });

  final WatchHistoryItem item;
  final bool isPhone;
  final VoidCallback onResume;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ext = context.qmColors;
    final progress = item.durationSecs > 0
        ? (item.lastPlayPosition / item.durationSecs).clamp(0.0, 1.0)
        : (item.lastStudyRate != null
            ? (item.lastStudyRate! > 1
                    ? item.lastStudyRate! / 100.0
                    : item.lastStudyRate!)
                .clamp(0.0, 1.0)
            : 0.0);
    final pct = (progress * 100).round();

    final thumb = ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: SizedBox(
        width: isPhone ? double.infinity : 196,
        child: AspectRatio(
          aspectRatio: 16 / 9,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (item.coverUrl != null && item.coverUrl!.isNotEmpty)
                CachedNetworkImage(
                  imageUrl: item.coverUrl!,
                  fit: BoxFit.cover,
                  errorWidget: (_, _, _) => _thumbPlaceholder(cs),
                )
              else
                _thumbPlaceholder(cs),
              Positioned(
                right: 8,
                bottom: 8,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.72),
                    borderRadius: BorderRadius.circular(7),
                  ),
                  child: Text(
                    '$pct%',
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    final details = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (item.courseTitle.isNotEmpty)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
            decoration: BoxDecoration(
              color: cs.primaryContainer.withValues(alpha: 0.75),
              borderRadius: BorderRadius.circular(7),
            ),
            child: Text(
              item.courseTitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: cs.onPrimaryContainer,
              ),
            ),
          ),
        const SizedBox(height: 6),
        Text(
          item.lessonTitle,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context)
              .textTheme
              .titleSmall
              ?.copyWith(fontWeight: FontWeight.w700, height: 1.35),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Icon(Icons.play_arrow_rounded, size: 15, color: cs.primary),
            const SizedBox(width: 4),
            Text(
              '已看 ${formatDurationSecs(item.lastPlayPosition)} / ${formatDurationSecs(item.durationSecs)}',
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: cs.onSurface,
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
            ),
            const Spacer(),
            if (item.watchedAt.isNotEmpty)
              Flexible(
                child: Text(
                  formatTimestamp(item.watchedAt),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            value: progress,
            minHeight: 5,
            backgroundColor: ext.surfaceContainerHigh,
          ),
        ),
        const SizedBox(height: 10),
        Align(
          alignment: Alignment.centerRight,
          child: FilledButton.tonalIcon(
            onPressed: onResume,
            icon: const Icon(Icons.play_circle_filled_rounded, size: 18),
            label: const Text('继续播放'),
            style: FilledButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            ),
          ),
        ),
      ],
    );

    return QingMeiSectionCard(
      padding: const EdgeInsets.all(14),
      onTap: onResume,
      child: isPhone
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                thumb,
                const SizedBox(height: 12),
                details,
              ],
            )
          : Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                thumb,
                const SizedBox(width: 16),
                Expanded(child: details),
              ],
            ),
    );
  }

  Widget _thumbPlaceholder(ColorScheme cs) {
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
          size: 32,
          color: cs.onPrimaryContainer.withValues(alpha: 0.75),
        ),
      ),
    );
  }
}
