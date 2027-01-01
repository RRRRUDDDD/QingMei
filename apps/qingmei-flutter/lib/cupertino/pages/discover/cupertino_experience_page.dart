import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/controllers/controllers.dart';
import '../../../core/models/models.dart';
import '../../../core/state/app_providers.dart';
import '../../../core/theme/cupertino_theme.dart';
import '../../../core/theme/qingmei_theme.dart' show QingMeiBreakpoints;
import '../../widgets/cupertino_modal.dart';
import '../../widgets/cupertino_rich_content.dart';
import '../../widgets/cupertino_state_views.dart';
import '../../widgets/cupertino_toast.dart';

/// Pure Apple HIG Experience Posts page with category pills, master-detail reader & likes.
class CupertinoExperiencePage extends ConsumerStatefulWidget {
  const CupertinoExperiencePage({super.key});

  @override
  ConsumerState<CupertinoExperiencePage> createState() =>
      _CupertinoExperiencePageState();
}

class _CupertinoExperiencePageState
    extends ConsumerState<CupertinoExperiencePage> {
  final PaginatedListController<ExperiencePostSummary> _listCtrl =
      PaginatedListController<ExperiencePostSummary>();
  final RequestGenerationGuard _detailGuard = RequestGenerationGuard();
  List<ExperienceCategoryTab> _tabs = const [];
  String? _selectedCategoryId;

  ExperiencePostDetail? _activeDetail;
  bool _loadingDetail = false;

  @override
  void initState() {
    super.initState();
    Future.microtask(_loadInitial);
  }

  @override
  void dispose() {
    _detailGuard.invalidate();
    _listCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadInitial() async {
    try {
      final tabs = await ref.read(qingMeiApiProvider).expCategoryTabs();
      if (mounted) setState(() => _tabs = tabs);
    } catch (_) {}
    await _loadPosts(reset: true);
  }

  Future<void> _loadPosts({required bool reset}) async {
    final categoryId = _selectedCategoryId;
    final ok = await _listCtrl.load(
      reset: reset,
      fetcher: (next) => ref.read(qingMeiApiProvider).expList(
            categoryId: categoryId,
            pageNum: next,
            pageSize: 20,
          ),
      onLoadMoreError: (e) {
        if (mounted) showCupertinoToast(context, '加载更多失败：$e', isError: true);
      },
    );
    if (ok &&
        reset &&
        mounted &&
        _listCtrl.items.isNotEmpty &&
        QingMeiBreakpoints.supportsMasterDetail(
          MediaQuery.sizeOf(context).width,
        )) {
      _openDetail(_listCtrl.items.first.id, openSheetOnPhone: false);
    }
  }

  Future<void> _openDetail(
    String postId, {
    required bool openSheetOnPhone,
  }) async {
    final token = _detailGuard.next();
    setState(() => _loadingDetail = true);
    try {
      final detail = await ref.read(qingMeiApiProvider).expDetail(postId);
      if (!mounted || !_detailGuard.isCurrent(token)) return;
      setState(() {
        _activeDetail = detail;
        _loadingDetail = false;
      });
      if (openSheetOnPhone &&
          !QingMeiBreakpoints.supportsMasterDetail(
            MediaQuery.sizeOf(context).width,
          )) {
        showCupertinoAdaptiveModal<void>(
          context: context,
          title: detail.summary.title,
          builder: (ctx) => _buildDetailContent(detail, ctx.qmCupertino),
        );
      }
    } catch (e) {
      if (!mounted || !_detailGuard.isCurrent(token)) return;
      setState(() => _loadingDetail = false);
      showCupertinoToast(context, '加载经验贴失败：$e', isError: true);
    }
  }

  Future<void> _toggleLike(ExperiencePostSummary post) async {
    HapticFeedback.selectionClick();
    final nextLiked = !post.isLiked;
    try {
      await ref.read(qingMeiApiProvider).expLike(post.id, nextLiked);
      if (!mounted) return;
      ExperiencePostSummary updatedSummary(ExperiencePostSummary s) =>
          ExperiencePostSummary(
            id: s.id,
            title: s.title,
            summary: s.summary,
            categoryId: s.categoryId,
            categoryName: s.categoryName,
            categoryNames: s.categoryNames,
            authorName: s.authorName,
            authorAvatar: s.authorAvatar,
            scoreBadge: s.scoreBadge,
            examYear: s.examYear,
            readCount: s.readCount,
            likeCount: (s.likeCount + (nextLiked ? 1 : -1)).clamp(0, 1 << 30),
            isLiked: nextLiked,
            coverUrl: s.coverUrl,
            publishedAt: s.publishedAt,
          );
      _listCtrl.updateItems(
        (cur) => [
          for (final item in cur)
            if (item.id == post.id) updatedSummary(item) else item,
        ],
      );
      if (_activeDetail?.summary.id == post.id) {
        setState(() {
          _activeDetail = ExperiencePostDetail(
            summary: updatedSummary(_activeDetail!.summary),
            contentHtml: _activeDetail!.contentHtml,
            tags: _activeDetail!.tags,
          );
        });
      }
    } catch (e) {
      if (mounted) showCupertinoToast(context, '点赞失败：$e', isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.qmCupertino;
    final width = MediaQuery.sizeOf(context).width;
    final isPhone = QingMeiBreakpoints.isPhone(width);
    final isWide = QingMeiBreakpoints.supportsMasterDetail(width);
    final padH = isPhone ? 16.0 : 28.0;

    return Padding(
      padding: EdgeInsets.fromLTRB(padH, isPhone ? 12 : 20, padH, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!isPhone) ...[
            const CupertinoPageHeader(
              title: '经验贴',
              subtitle: '上岸考生法考 / 法硕高分备考心得',
              leadingIcon: CupertinoIcons.sparkles,
            ),
            const SizedBox(height: 12),
          ],
          if (_tabs.isNotEmpty) ...[
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _catPill('全部', _selectedCategoryId == null, () {
                    setState(() => _selectedCategoryId = null);
                    _loadPosts(reset: true);
                  }, p),
                  const SizedBox(width: 8),
                  for (final t in _tabs) ...[
                    _catPill(t.name, _selectedCategoryId == t.id, () {
                      setState(() => _selectedCategoryId = t.id);
                      _loadPosts(reset: true);
                    }, p),
                    const SizedBox(width: 8),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 12),
          ],
          Expanded(
            child: ListenableBuilder(
              listenable: _listCtrl,
              builder: (context, _) {
                final state = _listCtrl.state;
                if (state.loading) return const CupertinoLoadingView();
                if (state.error != null) {
                  return CupertinoErrorView(
                    error: state.error!,
                    onRetry: () => _loadPosts(reset: true),
                  );
                }
                if (state.items.isEmpty) {
                  return const CupertinoEmptyView(
                    icon: CupertinoIcons.sparkles,
                    title: '暂无经验贴',
                  );
                }
                if (isWide) {
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 360,
                        child: _buildList(state, p, openSheet: false),
                      ),
                      const SizedBox(width: 16),
                      Expanded(child: _buildWideReader(p)),
                    ],
                  );
                }
                return _buildList(state, p, openSheet: true);
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _catPill(
    String label,
    bool selected,
    VoidCallback onTap,
    QingMeiCupertinoPalette p,
  ) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? p.accent : p.tertiaryFill,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w500,
            color: selected ? CupertinoColors.white : p.label,
            decoration: TextDecoration.none,
          ),
        ),
      ),
    );
  }

  Widget _buildList(
    PaginatedListState<ExperiencePostSummary> state,
    QingMeiCupertinoPalette p, {
    required bool openSheet,
  }) {
    final posts = state.items;
    return ListView.separated(
      padding: const EdgeInsets.only(bottom: 24),
      itemCount: posts.length + (state.hasMore ? 1 : 0),
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (ctx, i) {
        if (i == posts.length) {
          return Center(
            child: CupertinoButton.tinted(
              onPressed:
                  state.loadingMore ? null : () => _loadPosts(reset: false),
              child: state.loadingMore
                  ? const CupertinoActivityIndicator(radius: 8)
                  : const Text('加载更多', style: TextStyle(fontSize: 13.5)),
            ),
          );
        }
        final post = posts[i];
        final selected = !openSheet && _activeDetail?.summary.id == post.id;
        return CupertinoGroupedCard(
          padding: const EdgeInsets.all(14),
          color: selected ? p.accentTint : p.cardBg,
          onTap: () => _openDetail(post.id, openSheetOnPhone: openSheet),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                post.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: p.label,
                  decoration: TextDecoration.none,
                ),
              ),
              if (post.scoreBadge?.isNotEmpty == true) ...[
                const SizedBox(height: 6),
                CupertinoPillBadge(label: post.scoreBadge!, color: p.success),
              ],
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '${post.authorName ?? '匿名考生'} · ${post.readCount} 阅读',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: p.secondaryLabel,
                        decoration: TextDecoration.none,
                      ),
                    ),
                  ),
                  CupertinoButton(
                    padding: EdgeInsets.zero,
                    minimumSize: Size.zero,
                    onPressed: () => _toggleLike(post),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          post.isLiked
                              ? CupertinoIcons.hand_thumbsup_fill
                              : CupertinoIcons.hand_thumbsup,
                          size: 14,
                          color: post.isLiked ? p.accent : p.secondaryLabel,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          '${post.likeCount}',
                          style: TextStyle(
                            fontSize: 12,
                            color: post.isLiked ? p.accent : p.secondaryLabel,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildWideReader(QingMeiCupertinoPalette p) {
    if (_loadingDetail) return const CupertinoLoadingView();
    final detail = _activeDetail;
    if (detail == null) {
      return const CupertinoEmptyView(
        icon: CupertinoIcons.doc_richtext,
        title: '选择左侧经验贴阅读全文',
      );
    }
    return SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: 28),
      child: CupertinoGroupedCard(
        padding: const EdgeInsets.all(20),
        child: _buildDetailContent(detail, p),
      ),
    );
  }

  Widget _buildDetailContent(
    ExperiencePostDetail detail,
    QingMeiCupertinoPalette p,
  ) {
    final fontScale = ref.watch(preferencesProvider).fontScale;
    final s = detail.summary;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          s.title,
          style: TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w700,
            color: p.label,
            decoration: TextDecoration.none,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            if (s.authorName?.isNotEmpty == true)
              CupertinoPillBadge(label: s.authorName!, color: p.accent),
            if (s.scoreBadge?.isNotEmpty == true)
              CupertinoPillBadge(label: s.scoreBadge!, color: p.success),
            CupertinoPillBadge(
              label: '${s.readCount} 阅读',
              color: p.secondaryLabel,
            ),
          ],
        ),
        const SizedBox(height: 14),
        CupertinoRichHtmlView(
          html: detail.contentHtml,
          fontSize: 15 * fontScale,
        ),
      ],
    );
  }
}
