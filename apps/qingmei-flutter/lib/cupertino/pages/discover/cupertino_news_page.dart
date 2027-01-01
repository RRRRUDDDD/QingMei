import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/controllers/controllers.dart';
import '../../../core/models/models.dart';
import '../../../core/state/app_providers.dart';
import '../../../core/theme/cupertino_theme.dart';
import '../../../core/theme/qingmei_theme.dart' show QingMeiBreakpoints;
import '../../../core/utils/formatters.dart';
import '../../widgets/cupertino_modal.dart';
import '../../widgets/cupertino_rich_content.dart';
import '../../widgets/cupertino_state_views.dart';
import '../../widgets/cupertino_toast.dart';

/// Pure Apple HIG Exam News & Policy Announcements page with hot tags & master-detail reader.
class CupertinoNewsPage extends ConsumerStatefulWidget {
  const CupertinoNewsPage({super.key});

  @override
  ConsumerState<CupertinoNewsPage> createState() => _CupertinoNewsPageState();
}

class _CupertinoNewsPageState extends ConsumerState<CupertinoNewsPage> {
  final PaginatedListController<NewsSummary> _listCtrl =
      PaginatedListController<NewsSummary>();
  final RequestGenerationGuard _metaGuard = RequestGenerationGuard();
  final RequestGenerationGuard _detailGuard = RequestGenerationGuard();
  List<NewsCategory> _categories = const [];
  List<HotTagItem> _hotTags = const [];
  String? _selectedCategoryId;
  String? _selectedTag;

  NewsDetail? _activeDetail;
  bool _loadingDetail = false;

  @override
  void initState() {
    super.initState();
    Future.microtask(_loadInitial);
  }

  @override
  void dispose() {
    _metaGuard.invalidate();
    _detailGuard.invalidate();
    _listCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadInitial() async {
    final token = _metaGuard.next();
    final biz = ref.read(activeBusinessTypeProvider);
    final api = ref.read(qingMeiApiProvider);
    await Future.wait([
      api.newsCategories(biz).then((v) {
        if (mounted && _metaGuard.isCurrent(token)) {
          setState(() => _categories = v);
        }
      }).catchError((_) {}),
      api.newsHotTags(biz).then((v) {
        if (mounted && _metaGuard.isCurrent(token)) {
          setState(() => _hotTags = v);
        }
      }).catchError((_) {}),
    ]);
    if (!mounted || !_metaGuard.isCurrent(token)) return;
    await _loadNews(reset: true);
  }

  Future<void> _loadNews({required bool reset}) async {
    final biz = ref.read(activeBusinessTypeProvider);
    final categoryId = _selectedCategoryId;
    final tag = _selectedTag;
    final ok = await _listCtrl.load(
      reset: reset,
      fetcher: (next) => ref.read(qingMeiApiProvider).newsList(
            biz,
            categoryId: categoryId,
            tag: tag,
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
    String newsId, {
    required bool openSheetOnPhone,
  }) async {
    final token = _detailGuard.next();
    setState(() => _loadingDetail = true);
    try {
      final detail = await ref.read(qingMeiApiProvider).newsDetail(newsId);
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
      showCupertinoToast(context, '加载资讯失败：$e', isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<BusinessType>(activeBusinessTypeProvider, (prev, next) {
      if (prev != null && prev != next) {
        setState(() {
          _selectedCategoryId = null;
          _selectedTag = null;
          _activeDetail = null;
        });
        _loadInitial();
      }
    });
    final biz = ref.watch(activeBusinessTypeProvider);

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
            CupertinoPageHeader(
              title: '资讯',
              subtitle: '${biz.displayName}大纲变动、报考公告与热点政策',
              leadingIcon: CupertinoIcons.news_solid,
            ),
            const SizedBox(height: 12),
          ],
          if (_categories.isNotEmpty) ...[
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _pill('全部', _selectedCategoryId == null && _selectedTag == null,
                      () {
                    setState(() {
                      _selectedCategoryId = null;
                      _selectedTag = null;
                    });
                    _loadNews(reset: true);
                  }, p),
                  const SizedBox(width: 8),
                  for (final c in _categories) ...[
                    _pill(c.name, _selectedCategoryId == c.id, () {
                      setState(() {
                        _selectedCategoryId = c.id;
                        _selectedTag = null;
                      });
                      _loadNews(reset: true);
                    }, p),
                    const SizedBox(width: 8),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 8),
          ],
          if (_hotTags.isNotEmpty) ...[
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final t in _hotTags.take(10)) ...[
                    _pill('#${t.name}', _selectedTag == t.name, () {
                      setState(() {
                        _selectedTag = _selectedTag == t.name ? null : t.name;
                      });
                      _loadNews(reset: true);
                    }, p, subtle: true),
                    const SizedBox(width: 6),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 10),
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
                    onRetry: () => _loadNews(reset: true),
                  );
                }
                if (state.items.isEmpty) {
                  return const CupertinoEmptyView(
                    icon: CupertinoIcons.news,
                    title: '暂无资讯内容',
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

  Widget _pill(
    String label,
    bool selected,
    VoidCallback onTap,
    QingMeiCupertinoPalette p, {
    bool subtle = false,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: subtle ? 9 : 11,
          vertical: subtle ? 4 : 6,
        ),
        decoration: BoxDecoration(
          color: selected ? p.accent : p.tertiaryFill,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: subtle ? 12 : 12.5,
            fontWeight: FontWeight.w500,
            color: selected
                ? CupertinoColors.white
                : (subtle ? p.secondaryLabel : p.label),
            decoration: TextDecoration.none,
          ),
        ),
      ),
    );
  }

  Widget _buildList(
    PaginatedListState<NewsSummary> state,
    QingMeiCupertinoPalette p, {
    required bool openSheet,
  }) {
    final items = state.items;
    return ListView.separated(
      padding: const EdgeInsets.only(bottom: 24),
      itemCount: items.length + (state.hasMore ? 1 : 0),
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (ctx, i) {
        if (i == items.length) {
          return Center(
            child: CupertinoButton.tinted(
              onPressed:
                  state.loadingMore ? null : () => _loadNews(reset: false),
              child: state.loadingMore
                  ? const CupertinoActivityIndicator(radius: 8)
                  : const Text('加载更多', style: TextStyle(fontSize: 13.5)),
            ),
          );
        }
        final item = items[i];
        final selected = !openSheet && _activeDetail?.summary.id == item.id;
        return CupertinoGroupedCard(
          padding: const EdgeInsets.all(14),
          color: selected ? p.accentTint : p.cardBg,
          onTap: () => _openDetail(item.id, openSheetOnPhone: openSheet),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                item.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: p.label,
                  decoration: TextDecoration.none,
                ),
              ),
              if (item.summary?.isNotEmpty == true) ...[
                const SizedBox(height: 4),
                Text(
                  item.summary!,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: p.secondaryLabel,
                    decoration: TextDecoration.none,
                  ),
                ),
              ],
              const SizedBox(height: 8),
              Text(
                [
                  if (item.categoryName?.isNotEmpty == true) item.categoryName!,
                  '${item.readCount} 阅读',
                  if (item.publishedAt?.isNotEmpty == true)
                    formatTimestamp(item.publishedAt),
                ].join(' · '),
                style: TextStyle(
                  fontSize: 11.5,
                  color: p.secondaryLabel,
                  decoration: TextDecoration.none,
                ),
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
        icon: CupertinoIcons.news,
        title: '选择左侧资讯阅读正文',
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

  Widget _buildDetailContent(NewsDetail detail, QingMeiCupertinoPalette p) {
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
        Text(
          [
            if (detail.source?.isNotEmpty == true) detail.source!,
            if (detail.author?.isNotEmpty == true) detail.author!,
            if (s.publishedAt?.isNotEmpty == true)
              formatTimestamp(s.publishedAt),
            '${s.readCount} 阅读',
          ].join(' · '),
          style: TextStyle(
            fontSize: 12.5,
            color: p.secondaryLabel,
            decoration: TextDecoration.none,
          ),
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
