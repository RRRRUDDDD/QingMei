import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/models.dart';
import '../../core/state/app_providers.dart';
import '../../core/theme/qingmei_theme.dart';
import '../../core/utils/formatters.dart';
import '../../widgets/rich_content.dart';
import '../../widgets/state_views.dart';

/// 备考资讯页：
/// - 资讯分类 Chip 条（`newsCategories`）+ 热门标签筛选 Chip（`newsHotTags`）
/// - 横向“热门资讯”精选条（`newsHot`）+ 分页资讯列表（`newsList`）
/// - `>= 840dp` 双栏 Master-Detail 原生阅读器；`< 840dp` 手机端全高度详情弹窗阅读器
class NewsPage extends ConsumerStatefulWidget {
  const NewsPage({super.key});

  @override
  ConsumerState<NewsPage> createState() => _NewsPageState();
}

class _NewsPageState extends ConsumerState<NewsPage> {
  static const int _pageSize = 20;

  List<NewsCategory> _categories = const [];
  List<HotTagItem> _hotTags = const [];
  List<NewsSummary> _hotNews = const [];

  String? _selectedCategoryId;
  String? _selectedTag;

  final List<NewsSummary> _items = [];
  bool _loading = true;
  bool _loadingMore = false;
  Object? _error;
  int _pageNum = 1;
  bool _hasMore = false;

  String? _selectedNewsId;
  NewsDetail? _activeDetail;
  bool _loadingDetail = false;
  Object? _detailError;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final biz = ref.read(activeBusinessTypeProvider);
      _loadMeta(biz);
      _loadNewsList(biz, reset: true);
    });
  }

  Future<void> _loadMeta(BusinessType biz) async {
    final api = ref.read(qingMeiApiProvider);
    try {
      final results = await Future.wait([
        api.newsCategories(biz),
        api.newsHotTags(biz),
        api.newsHot(biz),
      ]);
      if (!mounted) return;
      final cats = List<NewsCategory>.from(results[0] as List<NewsCategory>)
        ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
      setState(() {
        _categories = cats;
        _hotTags = results[1] as List<HotTagItem>;
        _hotNews = results[2] as List<NewsSummary>;
      });
    } catch (_) {
      // Supplementary metadata; main feed error is surfaced cleanly.
    }
  }

  Future<void> _loadNewsList(BusinessType biz, {required bool reset}) async {
    if (reset) {
      setState(() {
        _loading = true;
        _error = null;
        _pageNum = 1;
      });
    } else {
      if (_loadingMore || !_hasMore) return;
      setState(() => _loadingMore = true);
    }

    final targetPage = reset ? 1 : _pageNum + 1;
    try {
      final res = await ref.read(qingMeiApiProvider).newsList(
            biz,
            categoryId: _selectedCategoryId,
            tag: _selectedTag,
            pageNum: targetPage,
            pageSize: _pageSize,
          );
      if (!mounted) return;
      setState(() {
        if (reset) {
          _items
            ..clear()
            ..addAll(res.records);
        } else {
          _items.addAll(res.records);
        }
        _pageNum = res.pageNum;
        _hasMore = res.hasMore;
        _loading = false;
        _loadingMore = false;
        _error = null;
      });

      final width = MediaQuery.sizeOf(context).width;
      if (reset &&
          QingMeiBreakpoints.supportsMasterDetail(width) &&
          _items.isNotEmpty) {
        final keepCurrent = _selectedNewsId != null &&
            _items.any((n) => n.id == _selectedNewsId);
        if (!keepCurrent) {
          _loadDetail(_items.first.id);
        }
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadingMore = false;
        if (reset) {
          _error = e;
        }
      });
      if (!reset) {
        showQingMeiSnackBar(context, '加载失败：$e', isError: true);
      }
    }
  }

  Future<void> _loadDetail(String newsId) async {
    setState(() {
      _selectedNewsId = newsId;
      _loadingDetail = true;
      _detailError = null;
    });
    try {
      final detail = await ref.read(qingMeiApiProvider).newsDetail(newsId);
      if (!mounted || _selectedNewsId != newsId) return;
      setState(() {
        _activeDetail = detail;
        _loadingDetail = false;
      });
    } catch (e) {
      if (!mounted || _selectedNewsId != newsId) return;
      setState(() {
        _loadingDetail = false;
        _detailError = e;
      });
    }
  }

  Future<void> _openNews(NewsSummary item, bool isMasterDetail) async {
    if (isMasterDetail) {
      await _loadDetail(item.id);
      return;
    }

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (ctx) {
        return SizedBox(
          height: MediaQuery.sizeOf(ctx).height * 0.88,
          child: _NewsDetailSheet(newsId: item.id),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final biz = ref.watch(activeBusinessTypeProvider);
    final fontScale = ref.watch(preferencesProvider).fontScale;

    ref.listen<BusinessType>(activeBusinessTypeProvider, (prev, next) {
      if (prev != next) {
        setState(() {
          _selectedCategoryId = null;
          _selectedTag = null;
          _selectedNewsId = null;
          _activeDetail = null;
        });
        _loadMeta(next);
        _loadNewsList(next, reset: true);
      }
    });

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final isMasterDetail = QingMeiBreakpoints.supportsMasterDetail(width);
        final isPhone = QingMeiBreakpoints.isPhone(width);
        final hPad = isPhone ? 14.0 : 22.0;

        if (!isMasterDetail) {
          return _buildFeedPane(
            context,
            biz: biz,
            hPad: hPad,
            isPhone: isPhone,
            isMasterDetail: false,
          );
        }

        final listWidth = (width * 0.42).clamp(350.0, 450.0);
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: listWidth,
              child: _buildFeedPane(
                context,
                biz: biz,
                hPad: 18,
                isPhone: false,
                isMasterDetail: true,
              ),
            ),
            const VerticalDivider(width: 1),
            Expanded(
              child: _buildDesktopDetailPane(context, fontScale),
            ),
          ],
        );
      },
    );
  }

  Widget _buildFeedPane(
    BuildContext context, {
    required BusinessType biz,
    required double hPad,
    required bool isPhone,
    required bool isMasterDetail,
  }) {
    final cs = Theme.of(context).colorScheme;
    final ext = context.qmColors;

    return RefreshIndicator(
      onRefresh: () async {
        await Future.wait([
          _loadMeta(biz),
          _loadNewsList(biz, reset: true),
        ]);
      },
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverPadding(
            padding: EdgeInsets.fromLTRB(hPad, isPhone ? 14 : 20, hPad, 10),
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const QingMeiPageHeader(
                    title: '备考资讯',
                    icon: Icons.newspaper_rounded,
                  ),
                  if (_hotNews.isNotEmpty) ...[
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Icon(Icons.local_fire_department_rounded,
                            size: 16, color: ext.warning),
                        const SizedBox(width: 5),
                        Text(
                          '热门资讯',
                          style:
                              Theme.of(context).textTheme.labelLarge?.copyWith(
                                    fontWeight: FontWeight.w700,
                                  ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    SizedBox(
                      height: 92,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: _hotNews.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 10),
                        itemBuilder: (context, index) {
                          final hot = _hotNews[index];
                          final selected =
                              isMasterDetail && _selectedNewsId == hot.id;
                          return SizedBox(
                            width: 236,
                            child: Material(
                              color: selected
                                  ? cs.primaryContainer.withValues(alpha: 0.5)
                                  : ext.surfaceContainerLow,
                              borderRadius: BorderRadius.circular(16),
                              child: InkWell(
                                onTap: () => _openNews(hot, isMasterDetail),
                                borderRadius: BorderRadius.circular(16),
                                child: Container(
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(16),
                                    border: Border.all(
                                      color: selected
                                          ? cs.primary
                                          : ext.borderSubtle,
                                    ),
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Expanded(
                                        child: Text(
                                          hot.title,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w700,
                                            height: 1.35,
                                          ),
                                        ),
                                      ),
                                      Row(
                                        children: [
                                          Icon(Icons.visibility_outlined,
                                              size: 13,
                                              color: cs.onSurfaceVariant),
                                          const SizedBox(width: 4),
                                          Text(
                                            '${hot.readCount}',
                                            style: TextStyle(
                                              fontSize: 11.5,
                                              color: cs.onSurfaceVariant,
                                            ),
                                          ),
                                          const Spacer(),
                                          if (hot.categoryName != null &&
                                              hot.categoryName!
                                                  .trim()
                                                  .isNotEmpty)
                                            Flexible(
                                              child: Text(
                                                hot.categoryName!,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  fontSize: 11.5,
                                                  color: cs.primary,
                                                  fontWeight: FontWeight.w600,
                                                ),
                                              ),
                                            ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                  const SizedBox(height: 14),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        ChoiceChip(
                          label: const Text('全部'),
                          selected: _selectedCategoryId == null,
                          onSelected: (_) {
                            if (_selectedCategoryId != null) {
                              setState(() => _selectedCategoryId = null);
                              _loadNewsList(biz, reset: true);
                            }
                          },
                        ),
                        const SizedBox(width: 8),
                        for (final cat in _categories) ...[
                          ChoiceChip(
                            label: Text(cat.name),
                            selected: _selectedCategoryId == cat.id,
                            onSelected: (selected) {
                              final next = selected ? cat.id : null;
                              if (next != _selectedCategoryId) {
                                setState(() => _selectedCategoryId = next);
                                _loadNewsList(biz, reset: true);
                              }
                            },
                          ),
                          const SizedBox(width: 8),
                        ],
                      ],
                    ),
                  ),
                  if (_hotTags.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          Icon(Icons.tag_rounded,
                              size: 15, color: cs.onSurfaceVariant),
                          const SizedBox(width: 6),
                          for (final tag in _hotTags) ...[
                            Builder(
                              builder: (_) {
                                final tagKey = (tag.id != null &&
                                        tag.id!.trim().isNotEmpty)
                                    ? tag.id!.trim()
                                    : tag.name;
                                return FilterChip(
                                  label: Text(
                                    tag.count != null
                                        ? '${tag.name} (${tag.count})'
                                        : tag.name,
                                  ),
                                  selected: _selectedTag == tagKey,
                                  visualDensity: VisualDensity.compact,
                                  onSelected: (selected) {
                                    final next = selected ? tagKey : null;
                                    if (next != _selectedTag) {
                                      setState(() => _selectedTag = next);
                                      _loadNewsList(biz, reset: true);
                                    }
                                  },
                                );
                              },
                            ),
                            const SizedBox(width: 6),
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
          else if (_error != null)
            SliverFillRemaining(
              hasScrollBody: false,
              child: QingMeiErrorView(
                error: _error!,
                onRetry: () => _loadNewsList(biz, reset: true),
              ),
            )
          else if (_items.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: QingMeiEmptyView(
                icon: Icons.newspaper_outlined,
                title: '暂无资讯',
                action: (_selectedCategoryId != null || _selectedTag != null)
                    ? OutlinedButton.icon(
                        onPressed: () {
                          setState(() {
                            _selectedCategoryId = null;
                            _selectedTag = null;
                          });
                          _loadNewsList(biz, reset: true);
                        },
                        icon: const Icon(Icons.clear_all_rounded, size: 18),
                        label: const Text('清除筛选'),
                      )
                    : null,
              ),
            )
          else
            SliverPadding(
              padding: EdgeInsets.fromLTRB(hPad, 4, hPad, 24),
              sliver: SliverList.separated(
                itemCount: _items.length + (_hasMore ? 1 : 0),
                separatorBuilder: (_, _) => const SizedBox(height: 12),
                itemBuilder: (context, index) {
                  if (index == _items.length) {
                    return Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Center(
                        child: OutlinedButton.icon(
                          onPressed: _loadingMore
                              ? null
                              : () => _loadNewsList(biz, reset: false),
                          icon: _loadingMore
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                      strokeWidth: 2),
                                )
                              : const Icon(Icons.expand_more_rounded),
                          label: Text(_loadingMore ? '加载中...' : '加载更多'),
                        ),
                      ),
                    );
                  }
                  final item = _items[index];
                  final selected = isMasterDetail && _selectedNewsId == item.id;
                  return _NewsFeedCard(
                    item: item,
                    selected: selected,
                    onTap: () => _openNews(item, isMasterDetail),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildDesktopDetailPane(BuildContext context, double fontScale) {
    if (_selectedNewsId == null) {
      return const QingMeiEmptyView(
        icon: Icons.article_outlined,
        title: '选择一篇资讯',
      );
    }
    if (_loadingDetail) {
      return const QingMeiLoadingView(message: '加载中...');
    }
    if (_detailError != null) {
      return QingMeiErrorView(
        error: _detailError!,
        onRetry: () => _loadDetail(_selectedNewsId!),
      );
    }
    if (_activeDetail == null) {
      return const SizedBox.shrink();
    }
    return _NewsArticleBody(detail: _activeDetail!, fontScale: fontScale);
  }
}

class _NewsFeedCard extends StatelessWidget {
  const _NewsFeedCard({
    required this.item,
    required this.selected,
    required this.onTap,
  });

  final NewsSummary item;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ext = context.qmColors;
    final publishedText = formatTimestamp(item.publishedAt);

    return Material(
      color: selected
          ? cs.primaryContainer.withValues(alpha: 0.45)
          : ext.surfaceContainerLow,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: selected ? cs.primary : ext.borderSubtle,
              width: selected ? 1.5 : 1,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (item.categoryName != null &&
                            item.categoryName!.trim().isNotEmpty) ...[
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 2),
                            decoration: BoxDecoration(
                              color: cs.primaryContainer,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              item.categoryName!,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: cs.onPrimaryContainer,
                              ),
                            ),
                          ),
                          const SizedBox(height: 6),
                        ],
                        Text(
                          item.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style:
                              Theme.of(context).textTheme.titleMedium?.copyWith(
                                    fontWeight: FontWeight.w700,
                                    height: 1.35,
                                  ),
                        ),
                        if (item.summary != null &&
                            item.summary!.trim().isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Text(
                            stripHtmlTags(item.summary!),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context)
                                .textTheme
                                .bodySmall
                                ?.copyWith(
                                  color: cs.onSurfaceVariant,
                                  height: 1.5,
                                ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (item.coverUrl != null &&
                      item.coverUrl!.trim().isNotEmpty) ...[
                    const SizedBox(width: 12),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: CachedNetworkImage(
                        imageUrl: item.coverUrl!,
                        width: 82,
                        height: 68,
                        fit: BoxFit.cover,
                        errorWidget: (_, _, _) => Container(
                          width: 82,
                          height: 68,
                          color: ext.surfaceContainer,
                          child: Icon(Icons.newspaper_rounded,
                              color: cs.onSurfaceVariant),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              if (item.tags.isNotEmpty) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    for (final t in item.tags.take(3))
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 2),
                        decoration: BoxDecoration(
                          color: ext.surfaceContainerHigh,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          '#$t',
                          style: TextStyle(
                            fontSize: 11,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 10),
              Wrap(
                spacing: 12,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (publishedText.isNotEmpty)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.schedule_rounded,
                            size: 13.5, color: cs.onSurfaceVariant),
                        const SizedBox(width: 4),
                        Text(
                          publishedText,
                          style: TextStyle(
                            fontSize: 12,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.visibility_outlined,
                          size: 13.5, color: cs.onSurfaceVariant),
                      const SizedBox(width: 4),
                      Text(
                        '${item.readCount}',
                        style: TextStyle(
                          fontSize: 12,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NewsArticleBody extends StatelessWidget {
  const _NewsArticleBody({
    required this.detail,
    required this.fontScale,
  });

  final NewsDetail detail;
  final double fontScale;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ext = context.qmColors;
    final summary = detail.summary;
    final publishedText = formatTimestamp(summary.publishedAt);

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 32),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 780),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (summary.categoryName != null &&
                  summary.categoryName!.trim().isNotEmpty) ...[
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: cs.primaryContainer,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    summary.categoryName!,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: cs.onPrimaryContainer,
                    ),
                  ),
                ),
                const SizedBox(height: 10),
              ],
              Text(
                summary.title,
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                      height: 1.35,
                    ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 14,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (detail.author != null && detail.author!.trim().isNotEmpty)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.edit_outlined,
                            size: 15, color: cs.primary),
                        const SizedBox(width: 4),
                        Text(
                          detail.author!,
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  if (detail.source != null && detail.source!.trim().isNotEmpty)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.public_rounded,
                            size: 15, color: cs.onSurfaceVariant),
                        const SizedBox(width: 4),
                        Text(
                          '来源：${detail.source!}',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  if (publishedText.isNotEmpty)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.schedule_rounded,
                            size: 15, color: cs.onSurfaceVariant),
                        const SizedBox(width: 4),
                        Text(
                          publishedText,
                          style: TextStyle(
                            fontSize: 12.5,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.visibility_outlined,
                          size: 15, color: cs.onSurfaceVariant),
                      const SizedBox(width: 4),
                      Text(
                        '阅读 ${summary.readCount}',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              if (summary.coverUrl != null &&
                  summary.coverUrl!.trim().isNotEmpty) ...[
                const SizedBox(height: 16),
                ClipRRect(
                  borderRadius: BorderRadius.circular(18),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 280),
                    child: CachedNetworkImage(
                      imageUrl: summary.coverUrl!,
                      width: double.infinity,
                      fit: BoxFit.cover,
                      errorWidget: (_, _, _) => const SizedBox.shrink(),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 16),
              const Divider(height: 1),
              const SizedBox(height: 18),
              RichHtmlView(
                html: detail.contentHtml.trim().isNotEmpty
                    ? detail.contentHtml
                    : (summary.summary ?? '<p>暂无正文</p>'),
                fontSize: 15.5 * fontScale,
                lineHeight: 1.75,
              ),
              if (summary.tags.isNotEmpty) ...[
                const SizedBox(height: 20),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final tag in summary.tags)
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: ext.surfaceContainer,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: ext.borderSubtle),
                        ),
                        child: Text(
                          '#$tag',
                          style: TextStyle(
                            fontSize: 12,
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
      ),
    );
  }
}

class _NewsDetailSheet extends ConsumerStatefulWidget {
  const _NewsDetailSheet({required this.newsId});

  final String newsId;

  @override
  ConsumerState<_NewsDetailSheet> createState() => _NewsDetailSheetState();
}

class _NewsDetailSheetState extends ConsumerState<_NewsDetailSheet> {
  NewsDetail? _detail;
  bool _loading = true;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final d = await ref.read(qingMeiApiProvider).newsDetail(widget.newsId);
      if (!mounted) return;
      setState(() {
        _detail = d;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final fontScale = ref.watch(preferencesProvider).fontScale;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 12, 8),
          child: Row(
            children: [
              const Icon(Icons.newspaper_rounded, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '资讯详情',
                  style: Theme.of(context)
                      .textTheme
                      .titleMedium
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
              ),
              IconButton(
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close_rounded),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: _loading
              ? const QingMeiLoadingView(message: '加载中...')
              : _error != null
                  ? QingMeiErrorView(error: _error!, onRetry: _load)
                  : _detail == null
                      ? const SizedBox.shrink()
                      : _NewsArticleBody(
                          detail: _detail!,
                          fontScale: fontScale,
                        ),
        ),
      ],
    );
  }
}
