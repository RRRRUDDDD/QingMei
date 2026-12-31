import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/models/models.dart';
import '../../../core/state/app_providers.dart';
import '../../../core/theme/cupertino_theme.dart';
import '../../../core/theme/qingmei_theme.dart' show QingMeiBreakpoints;
import '../../widgets/cupertino_rich_content.dart';
import '../../widgets/cupertino_state_views.dart';

/// Pure Apple HIG Question Search page with Spotlight-style search field & single-question launch.
class CupertinoSearchQuestionPage extends ConsumerStatefulWidget {
  const CupertinoSearchQuestionPage({super.key});

  @override
  ConsumerState<CupertinoSearchQuestionPage> createState() =>
      _CupertinoSearchQuestionPageState();
}

class _CupertinoSearchQuestionPageState
    extends ConsumerState<CupertinoSearchQuestionPage> {
  final _ctrl = TextEditingController();
  final List<String> _recentKeywords = ['善意取得', '正当防卫', '表见代理', '诉讼时效'];

  bool _loading = false;
  Object? _error;
  List<QuestionSearchItem> _items = const [];
  int _total = 0;
  int _pageNum = 1;
  bool _hasMore = false;
  String _lastQuery = '';

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _search(String raw, {bool reset = true}) async {
    final kw = raw.trim();
    if (kw.isEmpty) return;

    if (reset) {
      if (!_recentKeywords.contains(kw)) {
        _recentKeywords.insert(0, kw);
        if (_recentKeywords.length > 8) _recentKeywords.removeLast();
      }
      setState(() {
        _loading = true;
        _error = null;
        _lastQuery = kw;
        _pageNum = 1;
      });
    }

    try {
      final biz = ref.read(activeBusinessTypeProvider);
      final targetPage = reset ? 1 : _pageNum + 1;
      final res = await ref.read(qingMeiApiProvider).qbSearchQuestions(
            QuestionSearchRequest(
              businessType: biz,
              keyword: kw,
              pageNum: targetPage,
              pageSize: 20,
            ),
          );
      if (!mounted) return;
      setState(() {
        if (reset) {
          _items = res.records;
        } else {
          _items = [..._items, ...res.records];
        }
        _total = res.total;
        _pageNum = targetPage;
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

  void _openSingleQuestion(QuestionSearchItem item) {
    final title = item.sourceName?.isNotEmpty == true ? item.sourceName! : '搜题练习';
    context.push(
      '/exercise/${Uri.encodeComponent(item.questionId)}?singleQuestion=true&subjective=${item.kind.isSubjective}&title=${Uri.encodeComponent(title)}',
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.qmCupertino;
    final width = MediaQuery.sizeOf(context).width;
    final isPhone = QingMeiBreakpoints.isPhone(width);
    final padH = isPhone ? 16.0 : 28.0;
    final fontScale = ref.watch(preferencesProvider).fontScale;

    return Padding(
      padding: EdgeInsets.fromLTRB(padH, isPhone ? 12 : 20, padH, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!isPhone) ...[
            const CupertinoPageHeader(
              title: '搜题',
              subtitle: '输入题干关键词或题号，单题直达精练',
              leadingIcon: CupertinoIcons.search,
            ),
            const SizedBox(height: 14),
          ],
          Row(
            children: [
              Expanded(
                child: CupertinoSearchTextField(
                  controller: _ctrl,
                  placeholder: '搜索题干、考点或题号...',
                  onSubmitted: (v) => _search(v, reset: true),
                ),
              ),
              const SizedBox(width: 8),
              CupertinoButton.filled(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                minimumSize: Size.zero,
                onPressed: () => _search(_ctrl.text, reset: true),
                child: const Text('搜索', style: TextStyle(fontSize: 13.5)),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              for (final kw in _recentKeywords)
                GestureDetector(
                  onTap: () {
                    _ctrl.text = kw;
                    _search(kw, reset: true);
                  },
                  child: CupertinoPillBadge(
                    label: kw,
                    color: p.secondaryLabel,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Expanded(
            child: _loading
                ? const CupertinoLoadingView(message: '搜索题目中...')
                : _error != null
                    ? CupertinoErrorView(
                        error: _error!,
                        onRetry: () => _search(_lastQuery, reset: true),
                      )
                    : _items.isEmpty
                        ? CupertinoEmptyView(
                            icon: CupertinoIcons.search,
                            title: _lastQuery.isEmpty ? '开始搜索题目' : '未找到相关题目',
                            subtitle: _lastQuery.isEmpty
                                ? '支持关键词检索并单题直达机考练习'
                                : '请尝试更换关键词或检查考试类型',
                          )
                        : ListView.separated(
                            padding: const EdgeInsets.only(bottom: 28),
                            itemCount: _items.length + (_hasMore ? 1 : 0),
                            separatorBuilder: (_, _) =>
                                const SizedBox(height: 10),
                            itemBuilder: (ctx, i) {
                              if (i == _items.length) {
                                return Center(
                                  child: CupertinoButton.tinted(
                                    onPressed: () =>
                                        _search(_lastQuery, reset: false),
                                    child: Text(
                                      '加载更多（${_items.length}/$_total）',
                                      style: const TextStyle(fontSize: 13.5),
                                    ),
                                  ),
                                );
                              }
                              final item = _items[i];
                              return CupertinoGroupedCard(
                                padding: const EdgeInsets.all(14),
                                onTap: () => _openSingleQuestion(item),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        CupertinoPillBadge(
                                          label: item.kind.label,
                                          color: p.accent,
                                        ),
                                        if (item.subjectName?.isNotEmpty ==
                                            true) ...[
                                          const SizedBox(width: 6),
                                          CupertinoPillBadge(
                                            label: item.subjectName!,
                                            color: p.indigo,
                                          ),
                                        ],
                                        if (item.year?.isNotEmpty == true) ...[
                                          const SizedBox(width: 6),
                                          CupertinoPillBadge(
                                            label: '${item.year}',
                                            color: p.secondaryLabel,
                                          ),
                                        ],
                                        const Spacer(),
                                        const CupertinoListTileChevron(),
                                      ],
                                    ),
                                    const SizedBox(height: 8),
                                    CupertinoRichHtmlView(
                                      html: item.stemSnippetHtml,
                                      fontSize: 14 * fontScale,
                                    ),
                                  ],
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
