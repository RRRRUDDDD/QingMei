import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/models.dart';
import '../../../core/state/app_providers.dart';
import '../../../core/theme/cupertino_theme.dart';
import '../../../core/theme/qingmei_theme.dart' show QingMeiBreakpoints;
import '../../../core/utils/formatters.dart';
import '../../widgets/cupertino_modal.dart';
import '../../widgets/cupertino_rich_content.dart';
import '../../widgets/cupertino_state_views.dart';
import '../../widgets/cupertino_toast.dart';

/// Pure Apple HIG Q&A (答疑) page with segmented tabs, expandable replies, and ask sheet.
class CupertinoQaPage extends ConsumerStatefulWidget {
  const CupertinoQaPage({super.key});

  @override
  ConsumerState<CupertinoQaPage> createState() => _CupertinoQaPageState();
}

class _CupertinoQaPageState extends ConsumerState<CupertinoQaPage> {
  QaTab _tab = QaTab.myQuestions;
  List<QaSubjectFilter> _subjects = const [];
  String? _selectedSubjectId;
  final List<QaItem> _items = [];
  final Set<String> _expandedIds = <String>{};
  bool _loading = true;
  Object? _error;
  int _pageNum = 1;
  bool _hasMore = false;

  @override
  void initState() {
    super.initState();
    Future.microtask(_loadInitial);
  }

  Future<void> _loadInitial() async {
    try {
      final subs = await ref.read(qingMeiApiProvider).studyQaSubjects();
      if (mounted) setState(() => _subjects = subs);
    } catch (_) {}
    await _load(reset: true);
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
      final api = ref.read(qingMeiApiProvider);
      final biz = ref.read(activeBusinessTypeProvider);
      final next = reset ? 1 : _pageNum + 1;
      final PageResult<QaItem> res;
      if (_tab == QaTab.collected) {
        res = await api.studyQaCollectList(biz, pageNum: next, pageSize: 20);
      } else {
        res = await api.studyQaList(
          _tab,
          subjectId: _selectedSubjectId,
          pageNum: next,
          pageSize: 20,
        );
      }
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

  Future<void> _openAskModal() async {
    final biz = ref.read(activeBusinessTypeProvider);
    final subs = _subjects.where((s) => s.businessType == biz).toList();
    String subjectId =
        subs.isNotEmpty ? subs.first.subjectId : (_selectedSubjectId ?? '');
    final titleCtrl = TextEditingController();
    final contentCtrl = TextEditingController();

    await showCupertinoAdaptiveModal<void>(
      context: context,
      title: '向老师提问',
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) {
          final p = ctx.qmCupertino;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (subs.isNotEmpty) ...[
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    for (final s in subs)
                      GestureDetector(
                        onTap: () => setModal(() => subjectId = s.subjectId),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: subjectId == s.subjectId
                                ? p.accent
                                : p.tertiaryFill,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            s.subjectName,
                            style: TextStyle(
                              fontSize: 12.5,
                              color: subjectId == s.subjectId
                                  ? CupertinoColors.white
                                  : p.label,
                              decoration: TextDecoration.none,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
              ],
              CupertinoTextField(
                controller: titleCtrl,
                placeholder: '问题标题',
                padding: const EdgeInsets.all(11),
              ),
              const SizedBox(height: 10),
              CupertinoTextField(
                controller: contentCtrl,
                minLines: 4,
                maxLines: 8,
                placeholder: '详细描述你的法律疑问或题干...',
                padding: const EdgeInsets.all(11),
              ),
            ],
          );
        },
      ),
      actionsBuilder: (ctx) => [
        CupertinoButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('取消'),
        ),
        CupertinoButton.filled(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          onPressed: () async {
            final title = titleCtrl.text.trim();
            final content = contentCtrl.text.trim();
            if (title.isEmpty || content.isEmpty) {
              showCupertinoToast(context, '请填写标题和内容', isError: true);
              return;
            }
            Navigator.of(ctx).pop();
            try {
              final created = await ref.read(qingMeiApiProvider).studyQaAsk(
                    QaAskRequest(
                      businessType: biz,
                      subjectId: subjectId,
                      title: title,
                      content: content,
                    ),
                  );
              if (!mounted) return;
              setState(() => _items.insert(0, created));
              showCupertinoToast(context, '提问已提交');
            } catch (e) {
              if (mounted) showCupertinoToast(context, '提交失败：$e', isError: true);
            }
          },
          child: const Text('提交提问', style: TextStyle(fontSize: 14)),
        ),
      ],
    );
    titleCtrl.dispose();
    contentCtrl.dispose();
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
                CupertinoPageHeader(
                  title: '答疑',
                  subtitle: '向专业教研老师提问与查看回复',
                  leadingIcon: CupertinoIcons.chat_bubble_2_fill,
                  actions: [
                    CupertinoButton.filled(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 7,
                      ),
                      minimumSize: Size.zero,
                      onPressed: _openAskModal,
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(CupertinoIcons.plus, size: 15),
                          SizedBox(width: 4),
                          Text('我要提问', style: TextStyle(fontSize: 13.5)),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
              ],
              Row(
                children: [
                  Expanded(
                    child: CupertinoSlidingSegmentedControl<QaTab>(
                      groupValue: _tab,
                      children: const {
                        QaTab.myQuestions: Padding(
                          padding: EdgeInsets.symmetric(vertical: 6),
                          child: Text('我的提问', style: TextStyle(fontSize: 13)),
                        ),
                        QaTab.myAnswers: Padding(
                          padding: EdgeInsets.symmetric(vertical: 6),
                          child: Text('已回复', style: TextStyle(fontSize: 13)),
                        ),
                        QaTab.collected: Padding(
                          padding: EdgeInsets.symmetric(vertical: 6),
                          child: Text('收藏', style: TextStyle(fontSize: 13)),
                        ),
                      },
                      onValueChanged: (v) {
                        if (v == null || v == _tab) return;
                        HapticFeedback.selectionClick();
                        setState(() => _tab = v);
                        _load(reset: true);
                      },
                    ),
                  ),
                  if (isPhone) ...[
                    const SizedBox(width: 8),
                    CupertinoButton.filled(
                      padding: const EdgeInsets.all(8),
                      minimumSize: const Size(34, 34),
                      onPressed: _openAskModal,
                      child: const Icon(CupertinoIcons.plus, size: 17),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 14),
              if (_loading)
                const CupertinoLoadingView()
              else if (_error != null)
                CupertinoErrorView(
                  error: _error!,
                  onRetry: () => _load(reset: true),
                )
              else if (_items.isEmpty)
                const CupertinoEmptyView(
                  icon: CupertinoIcons.chat_bubble_2,
                  title: '暂无答疑记录',
                )
              else ...[
                for (final item in _items) ...[
                  _buildQaCard(item, p),
                  const SizedBox(height: 10),
                ],
                if (_hasMore)
                  Center(
                    child: CupertinoButton.tinted(
                      onPressed: () => _load(reset: false),
                      child: const Text('加载更多', style: TextStyle(fontSize: 13.5)),
                    ),
                  ),
              ],
            ]),
          ),
        ),
      ],
    );
  }

  Widget _buildQaCard(QaItem item, QingMeiCupertinoPalette p) {
    final expanded = _expandedIds.contains(item.id);
    return CupertinoGroupedCard(
      padding: const EdgeInsets.all(14),
      onTap: () => setState(() {
        if (!_expandedIds.remove(item.id)) _expandedIds.add(item.id);
      }),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (item.subjectName?.isNotEmpty == true) ...[
                CupertinoPillBadge(label: item.subjectName!, color: p.accent),
                const SizedBox(width: 6),
              ],
              CupertinoPillBadge(
                label: item.isResolved ? '已回复 (${item.replyCount})' : '待回复',
                color: item.isResolved ? p.success : p.warning,
              ),
              const Spacer(),
              Text(
                formatTimestamp(item.createdAt),
                style: TextStyle(
                  fontSize: 11.5,
                  color: p.secondaryLabel,
                  decoration: TextDecoration.none,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            item.title,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: p.label,
              decoration: TextDecoration.none,
            ),
          ),
          if (expanded) ...[
            if (item.contentHtml.isNotEmpty) ...[
              const SizedBox(height: 8),
              CupertinoRichHtmlView(html: item.contentHtml, fontSize: 14),
            ],
            for (final ans in item.answers) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(11),
                decoration: BoxDecoration(
                  color: p.groupedBg,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${ans.authorName}${ans.authorRole != null ? ' · ${ans.authorRole}' : ''}',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: p.accent,
                        decoration: TextDecoration.none,
                      ),
                    ),
                    const SizedBox(height: 5),
                    CupertinoRichHtmlView(html: ans.contentHtml, fontSize: 13.5),
                  ],
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }
}
