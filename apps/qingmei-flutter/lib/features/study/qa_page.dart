import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/models.dart';
import '../../core/state/app_providers.dart';
import '../../core/theme/qingmei_theme.dart';
import '../../core/utils/formatters.dart';
import '../../widgets/adaptive_modal.dart';
import '../../widgets/rich_content.dart';
import '../../widgets/state_views.dart';

/// 专业答疑页：
/// - 三个分页（我的提问 / 已回复 / 我的收藏）+ 未读回复角标提示
/// - 学科筛选 Chip 条与分页加载
/// - 可展开的富文本提问 + 老师回复对话线程
/// - “我要提问”浮动按钮弹出自适应弹窗/底栏提交问题
class QaPage extends ConsumerStatefulWidget {
  const QaPage({super.key});

  @override
  ConsumerState<QaPage> createState() => _QaPageState();
}

class _QaPageState extends ConsumerState<QaPage> {
  static const int _pageSize = 20;

  QaTab _activeTab = QaTab.myQuestions;
  String? _selectedSubjectId;
  QaUnreadStatus _unread = const QaUnreadStatus();
  List<QaSubjectFilter> _subjects = const [];

  final List<QaItem> _items = [];
  final Set<String> _expandedIds = <String>{};

  bool _loading = true;
  bool _loadingMore = false;
  Object? _error;
  int _pageNum = 1;
  bool _hasMore = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadMeta();
      _loadItems(reset: true);
    });
  }

  Future<void> _loadMeta() async {
    final api = ref.read(qingMeiApiProvider);
    try {
      final results = await Future.wait([
        api.studyQaUnread(),
        api.studyQaSubjects(),
      ]);
      if (!mounted) return;
      setState(() {
        _unread = results[0] as QaUnreadStatus;
        _subjects = results[1] as List<QaSubjectFilter>;
      });
    } catch (_) {
      // Meta endpoints are supplementary; list errors are handled separately.
    }
  }

  Future<void> _loadItems({required bool reset}) async {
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
    final api = ref.read(qingMeiApiProvider);
    final biz = ref.read(activeBusinessTypeProvider);

    try {
      final PageResult<QaItem> res;
      if (_activeTab == QaTab.collected) {
        res = await api.studyQaCollectList(
          biz,
          pageNum: targetPage,
          pageSize: _pageSize,
        );
      } else {
        res = await api.studyQaList(
          _activeTab,
          businessType: biz,
          subjectId: _selectedSubjectId,
          pageNum: targetPage,
          pageSize: _pageSize,
        );
      }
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

  List<QaSubjectFilter> _subjectsForBusiness(BusinessType biz) {
    final matching = _subjects.where((s) => s.businessType == biz).toList();
    return matching.isNotEmpty ? matching : _subjects;
  }

  List<QaItem> get _visibleItems {
    if (_activeTab == QaTab.collected && _selectedSubjectId != null) {
      return _items
          .where((e) => e.subjectId == _selectedSubjectId)
          .toList();
    }
    return _items;
  }

  Future<void> _openAskModal(BusinessType biz) async {
    final subjects = _subjectsForBusiness(biz);
    String selectedSubjectId = _selectedSubjectId ??
        (subjects.isNotEmpty ? subjects.first.subjectId : '');
    final subjectFallbackCtrl = TextEditingController(text: selectedSubjectId);
    final titleCtrl = TextEditingController();
    final contentCtrl = TextEditingController();
    bool submitting = false;

    final created = await showAdaptiveDialogOrSheet<QaItem>(
      context: context,
      title: '提问 · ${biz.displayName}',
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (subjects.isNotEmpty) ...[
                  DropdownButtonFormField<String>(
                    initialValue: subjects.any((s) => s.subjectId == selectedSubjectId)
                        ? selectedSubjectId
                        : subjects.first.subjectId,
                    decoration: const InputDecoration(
                      labelText: '学科',
                      prefixIcon: Icon(Icons.menu_book_rounded),
                    ),
                    items: [
                      for (final s in subjects)
                        DropdownMenuItem(
                          value: s.subjectId,
                          child: Text(s.subjectName),
                        ),
                    ],
                    onChanged: submitting
                        ? null
                        : (v) {
                            if (v != null) {
                              setModalState(() => selectedSubjectId = v);
                            }
                          },
                  ),
                ] else ...[
                  TextField(
                    controller: subjectFallbackCtrl,
                    enabled: !submitting,
                    decoration: const InputDecoration(
                      labelText: '学科（可选）',
                      hintText: '如刑法、民法',
                      prefixIcon: Icon(Icons.menu_book_rounded),
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                TextField(
                  controller: titleCtrl,
                  enabled: !submitting,
                  maxLength: 80,
                  decoration: const InputDecoration(
                    labelText: '标题',
                    hintText: '简述问题',
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: contentCtrl,
                  enabled: !submitting,
                  minLines: 4,
                  maxLines: 8,
                  decoration: const InputDecoration(
                    labelText: '详情',
                    hintText: '补充法条、题干或具体疑问',
                    alignLabelWithHint: true,
                  ),
                ),
              ],
            );
          },
        );
      },
      actionsBuilder: (ctx) => [
        TextButton(
          onPressed: submitting ? null : () => Navigator.of(ctx).pop(),
          child: const Text('取消'),
        ),
        StatefulBuilder(
          builder: (ctx, setBtnState) => FilledButton.icon(
            onPressed: submitting
                ? null
                : () async {
                    final title = titleCtrl.text.trim();
                    final content = contentCtrl.text.trim();
                    final subj = subjects.isNotEmpty
                        ? selectedSubjectId
                        : subjectFallbackCtrl.text.trim();
                    if (title.isEmpty) {
                      showQingMeiSnackBar(context, '请填写问题标题', isError: true);
                      return;
                    }
                    if (content.isEmpty) {
                      showQingMeiSnackBar(context, '请填写问题详情', isError: true);
                      return;
                    }
                    setBtnState(() => submitting = true);
                    try {
                      final item = await ref.read(qingMeiApiProvider).studyQaAsk(
                            QaAskRequest(
                              businessType: biz,
                              subjectId: subj,
                              title: title,
                              content: content,
                            ),
                          );
                      if (ctx.mounted) {
                        Navigator.of(ctx).pop(item);
                      }
                    } catch (e) {
                      setBtnState(() => submitting = false);
                      if (mounted) {
                        showQingMeiSnackBar(context, '提交失败：$e',
                            isError: true);
                      }
                    }
                  },
            icon: submitting
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.send_rounded, size: 18),
            label: Text(submitting ? '提交中...' : '提交'),
          ),
        ),
      ],
    );

    subjectFallbackCtrl.dispose();
    titleCtrl.dispose();
    contentCtrl.dispose();

    if (created != null && mounted) {
      showQingMeiSnackBar(context, '提问已提交');
      setState(() => _activeTab = QaTab.myQuestions);
      await _loadItems(reset: true);
    }
  }

  Future<void> _openReplyModal(QaItem item) async {
    final ctrl = TextEditingController();
    bool submitting = false;
    final sent = await showAdaptiveDialogOrSheet<bool>(
      context: context,
      title: '追问 / 回复',
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                item.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(ctx)
                    .textTheme
                    .titleSmall
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: ctrl,
                enabled: !submitting,
                minLines: 3,
                maxLines: 6,
                decoration: const InputDecoration(
                  labelText: '补充追问内容',
                  hintText: '写下您的追问或回复...',
                  alignLabelWithHint: true,
                ),
              ),
            ],
          ),
        );
      },
      actionsBuilder: (ctx) => [
        TextButton(
          onPressed: submitting ? null : () => Navigator.of(ctx).pop(false),
          child: const Text('取消'),
        ),
        StatefulBuilder(
          builder: (ctx, setBtnState) => FilledButton.icon(
            onPressed: submitting
                ? null
                : () async {
                    final text = ctrl.text.trim();
                    if (text.isEmpty) {
                      showQingMeiSnackBar(context, '请输入回复内容', isError: true);
                      return;
                    }
                    setBtnState(() => submitting = true);
                    try {
                      await ref.read(qingMeiApiProvider).studyQaAnswer(
                            QaAnswerRequest(
                              qaId: item.id,
                              content: text,
                            ),
                          );
                      if (ctx.mounted) Navigator.of(ctx).pop(true);
                    } catch (e) {
                      setBtnState(() => submitting = false);
                      if (mounted) {
                        showQingMeiSnackBar(context, '发送失败：$e', isError: true);
                      }
                    }
                  },
            icon: submitting
                ? const SizedBox(
                    width: 15,
                    height: 15,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.send_rounded, size: 17),
            label: Text(submitting ? '发送中...' : '发送'),
          ),
        ),
      ],
    );
    ctrl.dispose();
    if (sent == true && mounted) {
      showQingMeiSnackBar(context, '回复已发送');
      await _loadItems(reset: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final biz = ref.watch(activeBusinessTypeProvider);
    final fontScale = ref.watch(preferencesProvider).fontScale;

    ref.listen<BusinessType>(activeBusinessTypeProvider, (prev, next) {
      if (prev != next) {
        _selectedSubjectId = null;
        _loadMeta();
        _loadItems(reset: true);
      }
    });

    final width = MediaQuery.sizeOf(context).width;
    final isPhone = QingMeiBreakpoints.isPhone(width);
    final hPad = isPhone ? 14.0 : 24.0;
    final cs = Theme.of(context).colorScheme;
    final subjects = _subjectsForBusiness(biz);
    final visible = _visibleItems;

    return Scaffold(
      backgroundColor: Colors.transparent,
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _openAskModal(biz),
        icon: const Icon(Icons.add_comment_rounded),
        label: const Text('我要提问'),
      ),
      body: RefreshIndicator(
        onRefresh: () async {
          await Future.wait([_loadMeta(), _loadItems(reset: true)]);
        },
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverPadding(
              padding: EdgeInsets.fromLTRB(hPad, isPhone ? 14 : 22, hPad, 12),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    QingMeiPageHeader(
                      title: '专业答疑',
                      icon: Icons.forum_rounded,
                      actions: [
                        if (_unread.hasUnread && _unread.unreadCount > 0)
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 6),
                            decoration: BoxDecoration(
                              color: cs.errorContainer,
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.mark_chat_unread_rounded,
                                    size: 16, color: cs.onErrorContainer),
                                const SizedBox(width: 6),
                                Text(
                                  '${_unread.unreadCount} 条未读',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                    color: cs.onErrorContainer,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        FilledButton.tonalIcon(
                          onPressed: () => _openAskModal(biz),
                          icon: const Icon(Icons.edit_rounded, size: 17),
                          label: const Text('我要提问'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: SegmentedButton<QaTab>(
                        showSelectedIcon: false,
                        selected: {_activeTab},
                        onSelectionChanged: (selection) {
                          final next = selection.first;
                          if (next != _activeTab) {
                            setState(() => _activeTab = next);
                            _loadItems(reset: true);
                          }
                        },
                        segments: [
                          for (final tab in QaTab.values)
                            ButtonSegment<QaTab>(
                              value: tab,
                              label: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(tab.label),
                                  if (tab == QaTab.myAnswers &&
                                      _unread.hasUnread &&
                                      _unread.unreadCount > 0) ...[
                                    const SizedBox(width: 6),
                                    Badge.count(count: _unread.unreadCount),
                                  ],
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (subjects.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            ChoiceChip(
                              label: const Text('全部学科'),
                              selected: _selectedSubjectId == null,
                              onSelected: (_) {
                                if (_selectedSubjectId != null) {
                                  setState(() => _selectedSubjectId = null);
                                  if (_activeTab != QaTab.collected) {
                                    _loadItems(reset: true);
                                  }
                                }
                              },
                            ),
                            const SizedBox(width: 8),
                            for (final subj in subjects) ...[
                              ChoiceChip(
                                label: Text(subj.subjectName),
                                selected: _selectedSubjectId == subj.subjectId,
                                onSelected: (selected) {
                                  final nextId =
                                      selected ? subj.subjectId : null;
                                  if (nextId != _selectedSubjectId) {
                                    setState(() => _selectedSubjectId = nextId);
                                    if (_activeTab != QaTab.collected) {
                                      _loadItems(reset: true);
                                    }
                                  }
                                },
                              ),
                              const SizedBox(width: 8),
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
                  onRetry: () => _loadItems(reset: true),
                ),
              )
            else if (visible.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: QingMeiEmptyView(
                  icon: Icons.forum_outlined,
                  title: '暂无答疑',
                  action: FilledButton.icon(
                    onPressed: () => _openAskModal(biz),
                    icon: const Icon(Icons.add_comment_rounded, size: 18),
                    label: const Text('我要提问'),
                  ),
                ),
              )
            else
              SliverPadding(
                padding: EdgeInsets.fromLTRB(hPad, 4, hPad, 88),
                sliver: SliverList.separated(
                  itemCount: visible.length + (_hasMore ? 1 : 0),
                  separatorBuilder: (_, _) => const SizedBox(height: 12),
                  itemBuilder: (context, index) {
                    if (index == visible.length) {
                      return Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Center(
                          child: OutlinedButton.icon(
                            onPressed: _loadingMore
                                ? null
                                : () => _loadItems(reset: false),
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
                    final item = visible[index];
                    final expanded = _expandedIds.contains(item.id);
                    return _QaCard(
                      item: item,
                      expanded: expanded,
                      fontScale: fontScale,
                      onReply: () => _openReplyModal(item),
                      onToggleExpand: () {
                        setState(() {
                          if (!_expandedIds.remove(item.id)) {
                            _expandedIds.add(item.id);
                          }
                        });
                      },
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _QaCard extends StatelessWidget {
  const _QaCard({
    required this.item,
    required this.expanded,
    required this.fontScale,
    required this.onToggleExpand,
    this.onReply,
  });

  final QaItem item;
  final bool expanded;
  final double fontScale;
  final VoidCallback onToggleExpand;
  final VoidCallback? onReply;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ext = context.qmColors;
    final timeText = formatTimestamp(item.createdAt);
    final preview = stripHtmlTags(item.contentHtml);
    final replyCount =
        item.replyCount > 0 ? item.replyCount : item.answers.length;

    return QingMeiSectionCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: onToggleExpand,
            borderRadius: BorderRadius.circular(20),
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (item.isUnread)
                        Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(
                            color: cs.error,
                            shape: BoxShape.circle,
                          ),
                        ),
                      if (item.subjectName != null &&
                          item.subjectName!.trim().isNotEmpty)
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 9, vertical: 3),
                          decoration: BoxDecoration(
                            color: cs.primaryContainer,
                            borderRadius: BorderRadius.circular(9),
                          ),
                          child: Text(
                            item.subjectName!,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: cs.onPrimaryContainer,
                            ),
                          ),
                        ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 9, vertical: 3),
                        decoration: BoxDecoration(
                          color: item.isResolved
                              ? ext.successContainer
                              : ext.warningContainer,
                          borderRadius: BorderRadius.circular(9),
                        ),
                        child: Text(
                          item.isResolved ? '已回复' : '待解答',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: item.isResolved ? ext.success : ext.warning,
                          ),
                        ),
                      ),
                      if (item.isCollected)
                        Icon(Icons.bookmark_rounded,
                            size: 16, color: cs.primary),
                      if (timeText.isNotEmpty)
                        Text(
                          timeText,
                          style: TextStyle(
                            fontSize: 12,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(
                          item.title,
                          style:
                              Theme.of(context).textTheme.titleMedium?.copyWith(
                                    fontWeight: FontWeight.w700,
                                  ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Icon(
                        expanded
                            ? Icons.keyboard_arrow_up_rounded
                            : Icons.keyboard_arrow_down_rounded,
                        color: cs.onSurfaceVariant,
                      ),
                    ],
                  ),
                  if (!expanded && preview.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      preview,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                    ),
                  ],
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Icon(Icons.chat_bubble_outline_rounded,
                          size: 15, color: cs.onSurfaceVariant),
                      const SizedBox(width: 5),
                      Text(
                        '$replyCount 条回复',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: cs.onSurfaceVariant,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      if (item.authorName != null &&
                          item.authorName!.trim().isNotEmpty) ...[
                        const SizedBox(width: 14),
                        Icon(Icons.person_outline_rounded,
                            size: 15, color: cs.onSurfaceVariant),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            item.authorName!,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12.5,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ),
          if (expanded) ...[
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (item.contentHtml.trim().isNotEmpty) ...[
                    Text(
                      '问题详情',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: ext.surfacePaper,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: ext.borderSubtle),
                      ),
                      child: RichHtmlView(
                        html: item.contentHtml,
                        fontSize: 14.5 * fontScale,
                      ),
                    ),
                    const SizedBox(height: 16),
                  ],
                  Text(
                    '回复（${item.answers.length}）',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: cs.primary,
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (item.answers.isEmpty)
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: ext.surfaceContainer,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.hourglass_empty_rounded,
                              size: 18, color: cs.onSurfaceVariant),
                          const SizedBox(width: 8),
                          const Expanded(
                            child: Text('等待老师回复'),
                          ),
                        ],
                      ),
                    )
                  else
                    for (int i = 0; i < item.answers.length; i++) ...[
                      if (i > 0) const SizedBox(height: 10),
                      _AnswerThreadBubble(
                        answer: item.answers[i],
                        fontScale: fontScale,
                      ),
                    ],
                  if (onReply != null) ...[
                    const SizedBox(height: 12),
                    Align(
                      alignment: Alignment.centerRight,
                      child: OutlinedButton.icon(
                        onPressed: onReply,
                        icon: const Icon(Icons.reply_rounded, size: 17),
                        label: const Text('追问 / 回复'),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _AnswerThreadBubble extends StatelessWidget {
  const _AnswerThreadBubble({
    required this.answer,
    required this.fontScale,
  });

  final QaAnswerItem answer;
  final double fontScale;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ext = context.qmColors;
    final timeStr = formatTimestamp(answer.createdAt);

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: ext.surfaceContainer,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: ext.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              CircleAvatar(
                radius: 13,
                backgroundColor: cs.primaryContainer,
                child: Icon(Icons.school_rounded,
                    size: 15, color: cs.onPrimaryContainer),
              ),
              Text(
                answer.authorName.trim().isNotEmpty
                    ? answer.authorName
                    : '老师',
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (answer.authorRole != null &&
                  answer.authorRole!.trim().isNotEmpty)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(
                    color: cs.secondaryContainer,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    answer.authorRole!,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: cs.onSecondaryContainer,
                    ),
                  ),
                ),
              if (timeStr.isNotEmpty)
                Text(
                  timeStr,
                  style: TextStyle(fontSize: 11.5, color: cs.onSurfaceVariant),
                ),
            ],
          ),
          const SizedBox(height: 10),
          RichHtmlView(
            html: answer.contentHtml,
            fontSize: 14.5 * fontScale,
          ),
        ],
      ),
    );
  }
}
