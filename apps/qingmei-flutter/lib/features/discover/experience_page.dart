import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/models.dart';
import '../../core/state/app_providers.dart';
import '../../core/theme/qingmei_theme.dart';
import '../../core/utils/formatters.dart';
import '../../widgets/rich_content.dart';
import '../../widgets/state_views.dart';

/// 高分经验贴页（覆盖 18 大分类）：
/// - 水平滚动分类 ChoiceChip 条（`expCategoryTabs`）
/// - 分页列表展示客观题/主观题分数徽章、阅读与点赞计数（`expList`）
/// - `>= 840dp` 双栏 Master-Detail 原生阅读器；`< 840dp` 手机端自适应弹窗阅读器
/// - 支持 `expDetail(postId)` 原生 `RichHtmlView` 渲染与交互式点赞（`expLike`）
class ExperiencePage extends ConsumerStatefulWidget {
  const ExperiencePage({super.key});

  @override
  ConsumerState<ExperiencePage> createState() => _ExperiencePageState();
}

class _ExperiencePageState extends ConsumerState<ExperiencePage> {
  static const int _pageSize = 20;

  List<ExperienceCategoryTab> _tabs = const [];
  String? _selectedCategoryId;

  final List<ExperiencePostSummary> _posts = [];
  bool _loading = true;
  bool _loadingMore = false;
  Object? _error;
  int _pageNum = 1;
  bool _hasMore = false;

  String? _selectedPostId;
  ExperiencePostDetail? _activeDetail;
  bool _loadingDetail = false;
  Object? _detailError;
  bool _togglingLike = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadCategories();
      _loadPosts(reset: true);
    });
  }

  Future<void> _loadCategories() async {
    try {
      final tabs = await ref.read(qingMeiApiProvider).expCategoryTabs();
      tabs.sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
      if (!mounted) return;
      setState(() => _tabs = tabs);
    } catch (_) {
      // Categories are supplementary; fallback to "全部".
    }
  }

  Future<void> _loadPosts({required bool reset}) async {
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
      final res = await ref.read(qingMeiApiProvider).expList(
            categoryId: _selectedCategoryId,
            pageNum: targetPage,
            pageSize: _pageSize,
          );
      if (!mounted) return;
      setState(() {
        if (reset) {
          _posts
            ..clear()
            ..addAll(res.records);
        } else {
          _posts.addAll(res.records);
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
          _posts.isNotEmpty) {
        final keepCurrent = _selectedPostId != null &&
            _posts.any((p) => p.id == _selectedPostId);
        if (!keepCurrent) {
          _loadDetail(_posts.first.id);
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
        showQingMeiSnackBar(context, '加载更多经验贴失败：$e', isError: true);
      }
    }
  }

  Future<void> _loadDetail(String postId) async {
    setState(() {
      _selectedPostId = postId;
      _loadingDetail = true;
      _detailError = null;
    });
    try {
      final detail = await ref.read(qingMeiApiProvider).expDetail(postId);
      if (!mounted || _selectedPostId != postId) return;
      setState(() {
        _activeDetail = detail;
        _loadingDetail = false;
      });
    } catch (e) {
      if (!mounted || _selectedPostId != postId) return;
      setState(() {
        _loadingDetail = false;
        _detailError = e;
      });
    }
  }

  void _applyLikeLocally(String postId, bool nextLiked) {
    setState(() {
      final idx = _posts.indexWhere((p) => p.id == postId);
      if (idx >= 0) {
        final p = _posts[idx];
        final delta = nextLiked ? 1 : -1;
        final nextCount = (p.likeCount + delta).clamp(0, 1 << 30);
        _posts[idx] = ExperiencePostSummary(
          id: p.id,
          title: p.title,
          summary: p.summary,
          categoryId: p.categoryId,
          categoryName: p.categoryName,
          categoryNames: p.categoryNames,
          authorName: p.authorName,
          authorAvatar: p.authorAvatar,
          objectiveScore: p.objectiveScore,
          subjectiveScore: p.subjectiveScore,
          scoreBadge: p.scoreBadge,
          examYear: p.examYear,
          readCount: p.readCount,
          likeCount: nextCount,
          viewsDisplay: p.viewsDisplay,
          likesDisplay: '$nextCount',
          isLiked: nextLiked,
          coverUrl: p.coverUrl,
          publishedAt: p.publishedAt,
        );
      }
      if (_activeDetail != null && _activeDetail!.summary.id == postId) {
        final s = _activeDetail!.summary;
        final delta = nextLiked ? 1 : -1;
        final nextCount = (s.likeCount + delta).clamp(0, 1 << 30);
        _activeDetail = ExperiencePostDetail(
          summary: ExperiencePostSummary(
            id: s.id,
            title: s.title,
            summary: s.summary,
            categoryId: s.categoryId,
            categoryName: s.categoryName,
            categoryNames: s.categoryNames,
            authorName: s.authorName,
            authorAvatar: s.authorAvatar,
            objectiveScore: s.objectiveScore,
            subjectiveScore: s.subjectiveScore,
            scoreBadge: s.scoreBadge,
            examYear: s.examYear,
            readCount: s.readCount,
            likeCount: nextCount,
            viewsDisplay: s.viewsDisplay,
            likesDisplay: '$nextCount',
            isLiked: nextLiked,
            coverUrl: s.coverUrl,
            publishedAt: s.publishedAt,
          ),
          contentHtml: _activeDetail!.contentHtml,
          tags: _activeDetail!.tags,
        );
      }
    });
  }

  Future<void> _toggleLike(ExperiencePostSummary summary) async {
    if (_togglingLike) return;
    final nextLiked = !summary.isLiked;
    setState(() => _togglingLike = true);
    _applyLikeLocally(summary.id, nextLiked);
    try {
      await ref.read(qingMeiApiProvider).expLike(summary.id, nextLiked);
      if (!mounted) return;
      setState(() => _togglingLike = false);
      showQingMeiSnackBar(context, nextLiked ? '已点赞该经验贴' : '已取消点赞');
    } catch (e) {
      if (!mounted) return;
      // Roll back optimistic toggle.
      _applyLikeLocally(summary.id, !nextLiked);
      setState(() => _togglingLike = false);
      showQingMeiSnackBar(context, '点赞操作失败：$e', isError: true);
    }
  }

  Future<void> _openPost(ExperiencePostSummary post, bool isMasterDetail) async {
    if (isMasterDetail) {
      await _loadDetail(post.id);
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
          child: _ExperienceDetailSheet(
            postSummary: post,
            onLikeChanged: (liked) => _applyLikeLocally(post.id, liked),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final fontScale = ref.watch(preferencesProvider).fontScale;

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final isMasterDetail = QingMeiBreakpoints.supportsMasterDetail(width);
        final isPhone = QingMeiBreakpoints.isPhone(width);
        final hPad = isPhone ? 14.0 : 22.0;

        if (!isMasterDetail) {
          return _buildFeedColumn(
            context,
            hPad: hPad,
            isPhone: isPhone,
            isMasterDetail: false,
          );
        }

        final listWidth = (width * 0.40).clamp(340.0, 440.0);
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: listWidth,
              child: _buildFeedColumn(
                context,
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

  Widget _buildFeedColumn(
    BuildContext context, {
    required double hPad,
    required bool isPhone,
    required bool isMasterDetail,
  }) {
    return RefreshIndicator(
      onRefresh: () async {
        await Future.wait([_loadCategories(), _loadPosts(reset: true)]);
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
                  QingMeiPageHeader(
                    title: '高分经验贴',
                    subtitle: _tabs.isNotEmpty
                        ? '覆盖 ${_tabs.length} 大备考分类，真实高分上岸心得'
                        : '精选高分上岸考友备考方法与复盘心得',
                    icon: Icons.auto_stories_rounded,
                  ),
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
                              _loadPosts(reset: true);
                            }
                          },
                        ),
                        const SizedBox(width: 8),
                        for (final tab in _tabs) ...[
                          ChoiceChip(
                            label: Text(tab.name),
                            selected: _selectedCategoryId == tab.id,
                            onSelected: (selected) {
                              final next = selected ? tab.id : null;
                              if (next != _selectedCategoryId) {
                                setState(() => _selectedCategoryId = next);
                                _loadPosts(reset: true);
                              }
                            },
                          ),
                          const SizedBox(width: 8),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (_loading)
            const SliverFillRemaining(
              hasScrollBody: false,
              child: QingMeiLoadingView(message: '正在加载高分经验贴...'),
            )
          else if (_error != null)
            SliverFillRemaining(
              hasScrollBody: false,
              child: QingMeiErrorView(
                error: _error!,
                onRetry: () => _loadPosts(reset: true),
              ),
            )
          else if (_posts.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: QingMeiEmptyView(
                icon: Icons.auto_stories_outlined,
                title: '当前分类暂无经验贴',
                subtitle: '切换其他备考分类探索更多高分上岸分享。',
                action: _selectedCategoryId != null
                    ? OutlinedButton.icon(
                        onPressed: () {
                          setState(() => _selectedCategoryId = null);
                          _loadPosts(reset: true);
                        },
                        icon: const Icon(Icons.clear_all_rounded, size: 18),
                        label: const Text('查看全部经验贴'),
                      )
                    : null,
              ),
            )
          else
            SliverPadding(
              padding: EdgeInsets.fromLTRB(hPad, 4, hPad, 24),
              sliver: SliverList.separated(
                itemCount: _posts.length + (_hasMore ? 1 : 0),
                separatorBuilder: (_, _) => const SizedBox(height: 12),
                itemBuilder: (context, index) {
                  if (index == _posts.length) {
                    return Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Center(
                        child: OutlinedButton.icon(
                          onPressed: _loadingMore
                              ? null
                              : () => _loadPosts(reset: false),
                          icon: _loadingMore
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                      strokeWidth: 2),
                                )
                              : const Icon(Icons.expand_more_rounded),
                          label: Text(_loadingMore ? '正在加载...' : '加载更多'),
                        ),
                      ),
                    );
                  }
                  final post = _posts[index];
                  final selected = isMasterDetail && _selectedPostId == post.id;
                  return _ExperienceFeedCard(
                    post: post,
                    selected: selected,
                    onTap: () => _openPost(post, isMasterDetail),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildDesktopDetailPane(BuildContext context, double fontScale) {
    if (_selectedPostId == null) {
      return const QingMeiEmptyView(
        icon: Icons.menu_book_rounded,
        title: '选择一篇经验贴开始阅读',
        subtitle: '点击左侧任意高分经验分享，在此处沉浸式阅读全文与点赞收藏。',
      );
    }
    if (_loadingDetail) {
      return const QingMeiLoadingView(message: '正在加载经验贴正文...');
    }
    if (_detailError != null) {
      return QingMeiErrorView(
        error: _detailError!,
        onRetry: () => _loadDetail(_selectedPostId!),
      );
    }
    if (_activeDetail == null) {
      return const SizedBox.shrink();
    }

    return _ExperienceArticleBody(
      detail: _activeDetail!,
      fontScale: fontScale,
      togglingLike: _togglingLike,
      onToggleLike: () => _toggleLike(_activeDetail!.summary),
    );
  }
}

class _ExperienceFeedCard extends StatelessWidget {
  const _ExperienceFeedCard({
    required this.post,
    required this.selected,
    required this.onTap,
  });

  final ExperiencePostSummary post;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ext = context.qmColors;
    final viewsText = post.viewsDisplay ?? '${post.readCount}';
    final likesText = post.likesDisplay ?? '${post.likeCount}';
    final categories = post.categoryNames.isNotEmpty
        ? post.categoryNames
        : [
            if (post.categoryName != null &&
                post.categoryName!.trim().isNotEmpty)
              post.categoryName!,
          ];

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
              _ScoreBadgeRow(post: post),
              if (_hasAnyScoreBadge(post)) const SizedBox(height: 8),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          post.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style:
                              Theme.of(context).textTheme.titleMedium?.copyWith(
                                    fontWeight: FontWeight.w700,
                                    height: 1.35,
                                  ),
                        ),
                        if (post.summary != null &&
                            post.summary!.trim().isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Text(
                            stripHtmlTags(post.summary!),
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
                  if (post.coverUrl != null &&
                      post.coverUrl!.trim().isNotEmpty) ...[
                    const SizedBox(width: 12),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: Image.network(
                        post.coverUrl!,
                        width: 72,
                        height: 72,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => Container(
                          width: 72,
                          height: 72,
                          color: ext.surfaceContainer,
                          child: Icon(Icons.auto_stories_rounded,
                              color: cs.onSurfaceVariant),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              if (categories.isNotEmpty) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    for (final c in categories.take(3))
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 2),
                        decoration: BoxDecoration(
                          color: ext.surfaceContainerHigh,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          c,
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
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (post.authorName != null &&
                      post.authorName!.trim().isNotEmpty)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.person_outline_rounded,
                            size: 14, color: cs.onSurfaceVariant),
                        const SizedBox(width: 4),
                        Text(
                          post.authorName!,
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
                          size: 14, color: cs.onSurfaceVariant),
                      const SizedBox(width: 4),
                      Text(
                        viewsText,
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
                      Icon(
                        post.isLiked
                            ? Icons.thumb_up_alt_rounded
                            : Icons.thumb_up_off_alt_rounded,
                        size: 14,
                        color: post.isLiked ? cs.primary : cs.onSurfaceVariant,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        likesText,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight:
                              post.isLiked ? FontWeight.w700 : FontWeight.w500,
                          color:
                              post.isLiked ? cs.primary : cs.onSurfaceVariant,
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

  bool _hasAnyScoreBadge(ExperiencePostSummary p) {
    return (p.scoreBadge?.trim().isNotEmpty ?? false) ||
        (p.objectiveScore?.trim().isNotEmpty ?? false) ||
        (p.subjectiveScore?.trim().isNotEmpty ?? false) ||
        (p.examYear?.trim().isNotEmpty ?? false);
  }
}

class _ScoreBadgeRow extends StatelessWidget {
  const _ScoreBadgeRow({required this.post});

  final ExperiencePostSummary post;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ext = context.qmColors;

    final badges = <Widget>[
      if (post.scoreBadge != null && post.scoreBadge!.trim().isNotEmpty)
        _ScorePill(
          icon: Icons.workspace_premium_rounded,
          label: post.scoreBadge!,
          bg: ext.warningContainer,
          fg: ext.warning,
        ),
      if (post.objectiveScore != null && post.objectiveScore!.trim().isNotEmpty)
        _ScorePill(
          icon: Icons.fact_check_rounded,
          label: '客观 ${post.objectiveScore}',
          bg: cs.primaryContainer,
          fg: cs.onPrimaryContainer,
        ),
      if (post.subjectiveScore != null &&
          post.subjectiveScore!.trim().isNotEmpty)
        _ScorePill(
          icon: Icons.edit_note_rounded,
          label: '主观 ${post.subjectiveScore}',
          bg: ext.successContainer,
          fg: ext.success,
        ),
      if (post.examYear != null && post.examYear!.trim().isNotEmpty)
        _ScorePill(
          icon: Icons.calendar_today_rounded,
          label: '${post.examYear}届',
          bg: cs.tertiaryContainer,
          fg: cs.onTertiaryContainer,
        ),
    ];

    if (badges.isEmpty) return const SizedBox.shrink();
    return Wrap(spacing: 6, runSpacing: 6, children: badges);
  }
}

class _ScorePill extends StatelessWidget {
  const _ScorePill({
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
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(9),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: fg),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              color: fg,
            ),
          ),
        ],
      ),
    );
  }
}

class _ExperienceArticleBody extends StatelessWidget {
  const _ExperienceArticleBody({
    required this.detail,
    required this.fontScale,
    required this.togglingLike,
    required this.onToggleLike,
  });

  final ExperiencePostDetail detail;
  final double fontScale;
  final bool togglingLike;
  final VoidCallback onToggleLike;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ext = context.qmColors;
    final summary = detail.summary;
    final publishedText = formatTimestamp(summary.publishedAt);
    final viewsText = summary.viewsDisplay ?? '${summary.readCount}';
    final likesText = summary.likesDisplay ?? '${summary.likeCount}';

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 32),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 780),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _ScoreBadgeRow(post: summary),
              const SizedBox(height: 12),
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
                  if (summary.authorName != null &&
                      summary.authorName!.trim().isNotEmpty)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.person_rounded,
                            size: 16, color: cs.primary),
                        const SizedBox(width: 5),
                        Text(
                          summary.authorName!,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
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
                              fontSize: 12.5, color: cs.onSurfaceVariant),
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
                        '阅读 $viewsText',
                        style: TextStyle(
                            fontSize: 12.5, color: cs.onSurfaceVariant),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 16),
              const Divider(height: 1),
              const SizedBox(height: 18),
              RichHtmlView(
                html: detail.contentHtml.trim().isNotEmpty
                    ? detail.contentHtml
                    : (summary.summary ?? '<p>暂无正文内容</p>'),
                fontSize: 15.5 * fontScale,
                lineHeight: 1.75,
              ),
              if (detail.tags.isNotEmpty) ...[
                const SizedBox(height: 20),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final tag in detail.tags)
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
              const SizedBox(height: 24),
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: ext.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: ext.borderSubtle),
                ),
                child: Wrap(
                  spacing: 12,
                  runSpacing: 10,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      summary.isLiked ? '感谢你的认可，祝早日高分上岸！' : '这篇高分经验对你有启发吗？',
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                    ),
                    summary.isLiked
                        ? FilledButton.icon(
                            onPressed: togglingLike ? null : onToggleLike,
                            icon: const Icon(Icons.thumb_up_alt_rounded,
                                size: 18),
                            label: Text('已赞 · $likesText'),
                          )
                        : OutlinedButton.icon(
                            onPressed: togglingLike ? null : onToggleLike,
                            icon: const Icon(Icons.thumb_up_off_alt_rounded,
                                size: 18),
                            label: Text('点赞 · $likesText'),
                          ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ExperienceDetailSheet extends ConsumerStatefulWidget {
  const _ExperienceDetailSheet({
    required this.postSummary,
    required this.onLikeChanged,
  });

  final ExperiencePostSummary postSummary;
  final ValueChanged<bool> onLikeChanged;

  @override
  ConsumerState<_ExperienceDetailSheet> createState() =>
      _ExperienceDetailSheetState();
}

class _ExperienceDetailSheetState
    extends ConsumerState<_ExperienceDetailSheet> {
  ExperiencePostDetail? _detail;
  bool _loading = true;
  Object? _error;
  bool _togglingLike = false;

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
      final d = await ref
          .read(qingMeiApiProvider)
          .expDetail(widget.postSummary.id);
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

  Future<void> _toggleLike() async {
    final detail = _detail;
    if (detail == null || _togglingLike) return;
    final currentLiked = detail.summary.isLiked;
    final nextLiked = !currentLiked;

    setState(() {
      _togglingLike = true;
      final s = detail.summary;
      final nextCount =
          (s.likeCount + (nextLiked ? 1 : -1)).clamp(0, 1 << 30);
      _detail = ExperiencePostDetail(
        summary: ExperiencePostSummary(
          id: s.id,
          title: s.title,
          summary: s.summary,
          categoryId: s.categoryId,
          categoryName: s.categoryName,
          categoryNames: s.categoryNames,
          authorName: s.authorName,
          authorAvatar: s.authorAvatar,
          objectiveScore: s.objectiveScore,
          subjectiveScore: s.subjectiveScore,
          scoreBadge: s.scoreBadge,
          examYear: s.examYear,
          readCount: s.readCount,
          likeCount: nextCount,
          viewsDisplay: s.viewsDisplay,
          likesDisplay: '$nextCount',
          isLiked: nextLiked,
          coverUrl: s.coverUrl,
          publishedAt: s.publishedAt,
        ),
        contentHtml: detail.contentHtml,
        tags: detail.tags,
      );
    });
    widget.onLikeChanged(nextLiked);

    try {
      await ref
          .read(qingMeiApiProvider)
          .expLike(detail.summary.id, nextLiked);
      if (!mounted) return;
      setState(() => _togglingLike = false);
      showQingMeiSnackBar(context, nextLiked ? '已点赞该经验贴' : '已取消点赞');
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _togglingLike = false;
        _detail = detail;
      });
      widget.onLikeChanged(currentLiked);
      showQingMeiSnackBar(context, '点赞操作失败：$e', isError: true);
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
              const Icon(Icons.auto_stories_rounded, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '高分经验全文',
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
              ? const QingMeiLoadingView(message: '正在加载经验贴正文...')
              : _error != null
                  ? QingMeiErrorView(error: _error!, onRetry: _load)
                  : _detail == null
                      ? const SizedBox.shrink()
                      : _ExperienceArticleBody(
                          detail: _detail!,
                          fontScale: fontScale,
                          togglingLike: _togglingLike,
                          onToggleLike: _toggleLike,
                        ),
        ),
      ],
    );
  }
}
