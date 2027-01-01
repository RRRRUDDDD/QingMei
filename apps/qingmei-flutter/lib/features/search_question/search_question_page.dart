import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/controllers/controllers.dart';
import '../../core/models/models.dart';
import '../../core/state/app_providers.dart';
import '../../core/theme/qingmei_theme.dart';
import '../../widgets/rich_content.dart';
import '../../widgets/state_views.dart';

/// Centered search bar for direct question search by keyword or question number.
class SearchQuestionPage extends ConsumerStatefulWidget {
  const SearchQuestionPage({super.key});

  @override
  ConsumerState<SearchQuestionPage> createState() => _SearchQuestionPageState();
}

class _SearchQuestionPageState extends ConsumerState<SearchQuestionPage> {
  static const _quickKeywords = [
    '善意取得',
    '正当防卫',
    '行政许可',
    '合同解除',
    '共同犯罪',
    '2024',
  ];

  final TextEditingController _queryController = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  final RequestGenerationGuard _searchGuard = RequestGenerationGuard();

  final List<QuestionSearchItem> _results = [];
  final List<String> _recentSearches = [];

  String _submittedKeyword = '';
  int _pageNum = 1;
  int _total = 0;
  bool _hasMore = false;
  bool _loading = false;
  bool _loadingMore = false;
  bool _hasSearched = false;
  Object? _error;

  void _onFocusChanged() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(_onFocusChanged);
  }

  @override
  void dispose() {
    _focusNode.removeListener(_onFocusChanged);
    _queryController.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  Future<void> _performSearch(String rawKeyword, {bool reset = true}) async {
    final keyword = rawKeyword.trim();
    if (keyword.isEmpty) {
      showQingMeiSnackBar(context, '请输入关键词或题号', isError: true);
      return;
    }

    final int token;
    if (reset) {
      token = _searchGuard.next();
      setState(() {
        _submittedKeyword = keyword;
        _pageNum = 1;
        _loading = true;
        _loadingMore = false;
        _error = null;
        _hasSearched = true;
        _results.clear();
        _recentSearches.remove(keyword);
        _recentSearches.insert(0, keyword);
        if (_recentSearches.length > 8) {
          _recentSearches.removeLast();
        }
      });
    } else {
      if (_loading || _loadingMore || !_hasMore) return;
      token = _searchGuard.current;
      setState(() => _loadingMore = true);
    }

    try {
      final biz = ref.read(activeBusinessTypeProvider);
      final api = ref.read(qingMeiApiProvider);
      final nextPage = reset ? 1 : _pageNum + 1;
      final page = await api.qbSearchQuestions(
        QuestionSearchRequest(
          businessType: biz,
          keyword: keyword,
          pageNum: nextPage,
          pageSize: 20,
        ),
      );
      if (!mounted || !_searchGuard.isCurrent(token)) return;
      setState(() {
        _pageNum = page.pageNum;
        _total = page.total;
        _hasMore = page.hasMore;
        _results.addAll(page.records);
        _loading = false;
        _loadingMore = false;
      });
    } catch (e) {
      if (!mounted || !_searchGuard.isCurrent(token)) return;
      setState(() {
        _error = e;
        _loading = false;
        _loadingMore = false;
      });
    }
  }

  void _openQuestion(QuestionSearchItem item) {
    final encodedId = Uri.encodeComponent(item.questionId);
    final rawTitle = (item.questionNo?.trim().isNotEmpty == true)
        ? item.questionNo!.trim()
        : '搜题直达';
    final query = Uri(queryParameters: {
      'title': rawTitle,
      'singleQuestion': 'true',
      if (item.kind.isSubjective) 'subjective': 'true',
    }).query;
    context.push('/exercise/$encodedId?$query');
  }

  @override
  Widget build(BuildContext context) {
    final biz = ref.watch(activeBusinessTypeProvider);
    ref.listen<BusinessType>(activeBusinessTypeProvider, (prev, next) {
      if (prev != next) {
        if (_submittedKeyword.isNotEmpty) {
          _performSearch(_submittedKeyword, reset: true);
        } else {
          setState(() {
            _results.clear();
            _total = 0;
            _hasMore = false;
            _hasSearched = false;
            _error = null;
          });
        }
      }
    });
    final prefs = ref.watch(preferencesProvider);
    final cs = Theme.of(context).colorScheme;
    final ext = context.qmColors;
    final width = MediaQuery.sizeOf(context).width;
    final isPhone = QingMeiBreakpoints.isPhone(width);
    final padH = isPhone ? 14.0 : 24.0;

    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(padH, 20, padH, 16),
          sliver: SliverToBoxAdapter(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 920),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    QingMeiPageHeader(
                      title: '${biz.displayName}搜题',
                      icon: Icons.manage_search_rounded,
                    ),
                    const SizedBox(height: 20),
                    // Centered search bar
                    Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 740),
                        child: Container(
                          padding: const EdgeInsets.all(6),
                          decoration: BoxDecoration(
                            color: ext.surfaceContainerLow,
                            borderRadius: BorderRadius.circular(28),
                            border: Border.all(
                              color: _focusNode.hasFocus
                                  ? cs.primary
                                  : ext.borderSubtle,
                              width: _focusNode.hasFocus ? 1.5 : 1,
                            ),
                          ),
                          child: Row(
                            children: [
                              const SizedBox(width: 10),
                              Icon(
                                Icons.search_rounded,
                                color: cs.primary,
                                size: 22,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: TextField(
                                  controller: _queryController,
                                  focusNode: _focusNode,
                                  textInputAction: TextInputAction.search,
                                  onChanged: (_) => setState(() {}),
                                  onSubmitted: (val) => _performSearch(val),
                                  decoration: InputDecoration(
                                    hintText: '搜索题干关键词或题号',
                                    border: InputBorder.none,
                                    enabledBorder: InputBorder.none,
                                    focusedBorder: InputBorder.none,
                                    filled: false,
                                    isDense: true,
                                    contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 4,
                                      vertical: 10,
                                    ),
                                  ),
                                ),
                              ),
                              if (_queryController.text.isNotEmpty)
                                IconButton(
                                  tooltip: '清空',
                                  visualDensity: VisualDensity.compact,
                                  onPressed: () {
                                    _queryController.clear();
                                    setState(() {});
                                  },
                                  icon: const Icon(Icons.close_rounded, size: 18),
                                ),
                              const SizedBox(width: 4),
                              FilledButton(
                                onPressed: _loading
                                    ? null
                                    : () => _performSearch(_queryController.text),
                                style: FilledButton.styleFrom(
                                  shape: const StadiumBorder(),
                                  padding: EdgeInsets.symmetric(
                                    horizontal: isPhone ? 14 : 20,
                                    vertical: 11,
                                  ),
                                ),
                                child: const Text('搜索'),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    // Quick suggestions & recent history
                    Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 740),
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          alignment: WrapAlignment.center,
                          children: [
                            if (_recentSearches.isNotEmpty)
                              for (final recent in _recentSearches)
                                ActionChip(
                                  avatar: const Icon(Icons.history_rounded, size: 15),
                                  label: Text(recent),
                                  onPressed: () {
                                    _queryController.text = recent;
                                    _performSearch(recent);
                                  },
                                )
                            else
                              for (final kw in _quickKeywords)
                                ActionChip(
                                  avatar: Icon(
                                    Icons.local_fire_department_outlined,
                                    size: 15,
                                    color: cs.primary,
                                  ),
                                  label: Text(kw),
                                  onPressed: () {
                                    _queryController.text = kw;
                                    _performSearch(kw);
                                  },
                                ),
                          ],
                        ),
                      ),
                    ),
                    if (_hasSearched && !_loading && _error == null) ...[
                      const SizedBox(height: 18),
                      Row(
                        children: [
                          Icon(
                            Icons.filter_list_rounded,
                            size: 16,
                            color: cs.onSurfaceVariant,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              '找到 $_total 道相关题目',
                              style: Theme.of(context)
                                  .textTheme
                                  .bodySmall
                                  ?.copyWith(color: cs.onSurfaceVariant),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
        if (!_hasSearched)
          const SliverFillRemaining(
            hasScrollBody: false,
            child: QingMeiEmptyView(
              icon: Icons.manage_search_rounded,
              title: '输入关键词或题号搜索',
            ),
          )
        else if (_loading)
          const SliverFillRemaining(
            hasScrollBody: false,
            child: QingMeiLoadingView(message: '搜索中...'),
          )
        else if (_error != null && _results.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: QingMeiErrorView(
              error: _error!,
              onRetry: () => _performSearch(_submittedKeyword),
            ),
          )
        else if (_results.isEmpty)
          const SliverFillRemaining(
            hasScrollBody: false,
            child: QingMeiEmptyView(
              icon: Icons.search_off_rounded,
              title: '没有找到相关题目',
            ),
          )
        else
          SliverPadding(
            padding: EdgeInsets.fromLTRB(padH, 0, padH, 28),
            sliver: SliverList.separated(
              itemCount: _results.length + (_hasMore ? 1 : 0),
              separatorBuilder: (_, _) => const SizedBox(height: 12),
              itemBuilder: (context, index) {
                if (index == _results.length) {
                  return Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Center(
                      child: OutlinedButton.icon(
                        onPressed: _loadingMore
                            ? null
                            : () => _performSearch(_submittedKeyword, reset: false),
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
                final item = _results[index];
                return Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 920),
                    child: _SearchQuestionCard(
                      item: item,
                      index: index + 1,
                      fontScale: prefs.fontScale,
                      onOpen: () => _openQuestion(item),
                    ),
                  ),
                );
              },
            ),
          ),
      ],
    );
  }
}

class _SearchQuestionCard extends StatelessWidget {
  const _SearchQuestionCard({
    required this.item,
    required this.index,
    required this.fontScale,
    required this.onOpen,
  });

  final QuestionSearchItem item;
  final int index;
  final double fontScale;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ext = context.qmColors;

    return QingMeiSectionCard(
      padding: const EdgeInsets.all(16),
      onTap: onOpen,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                decoration: BoxDecoration(
                  color: cs.primaryContainer,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  item.kind.label,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: cs.onPrimaryContainer,
                  ),
                ),
              ),
              if (item.questionNo != null && item.questionNo!.isNotEmpty)
                _MetaBadge(
                  icon: Icons.tag_rounded,
                  label: item.questionNo!,
                  bgColor: ext.surfaceContainer,
                  fgColor: cs.onSurface,
                ),
              if (item.year != null && item.year!.isNotEmpty)
                _MetaBadge(
                  icon: Icons.calendar_today_rounded,
                  label: '${item.year}年',
                  bgColor: ext.surfaceContainer,
                  fgColor: cs.onSurfaceVariant,
                ),
              if (item.subjectName != null && item.subjectName!.isNotEmpty)
                _MetaBadge(
                  icon: Icons.menu_book_outlined,
                  label: item.subjectName!,
                  bgColor: cs.secondaryContainer.withValues(alpha: 0.7),
                  fgColor: cs.onSecondaryContainer,
                ),
              if (item.hasVideoAnalysis)
                _MetaBadge(
                  icon: Icons.play_circle_outline_rounded,
                  label: '视频解析',
                  bgColor: cs.tertiaryContainer,
                  fgColor: cs.onTertiaryContainer,
                ),
            ],
          ),
          const SizedBox(height: 12),
          if (item.stemSnippetHtml.trim().isNotEmpty)
            RichHtmlView(
              html: item.stemSnippetHtml,
              fontSize: 14.5 * fontScale,
              lineHeight: 1.6,
            )
          else
            Text(
              '题目 #$index（ID: ${item.questionId}）',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          const SizedBox(height: 12),
          Row(
            children: [
              if (item.sourceName != null && item.sourceName!.isNotEmpty)
                Expanded(
                  child: Text(
                    item.sourceName!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context)
                        .textTheme
                        .labelSmall
                        ?.copyWith(color: cs.onSurfaceVariant),
                  ),
                )
              else
                const Spacer(),
              const SizedBox(width: 8),
              FilledButton.tonalIcon(
                onPressed: onOpen,
                icon: const Icon(Icons.arrow_forward_rounded, size: 16),
                label: const Text('开始做题'),
                style: FilledButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _MetaBadge extends StatelessWidget {
  const _MetaBadge({
    required this.icon,
    required this.label,
    required this.bgColor,
    required this.fgColor,
  });

  final IconData icon;
  final String label;
  final Color bgColor;
  final Color fgColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: fgColor),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: fgColor,
            ),
          ),
        ],
      ),
    );
  }
}
