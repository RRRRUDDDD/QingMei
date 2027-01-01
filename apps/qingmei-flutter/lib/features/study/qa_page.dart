import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/controllers/controllers.dart';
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
/// - 完整对话详情弹窗（自动已读、追问/回复、未回复编辑原问、收藏切换、多维星级评价、感谢并结束）
/// - “我要提问”浮动按钮弹出自适应弹窗/底栏提交问题
class QaPage extends ConsumerStatefulWidget {
  const QaPage({super.key});

  @override
  ConsumerState<QaPage> createState() => _QaPageState();
}

class _QaPageState extends ConsumerState<QaPage> {
  static const int _pageSize = 20;

  final RequestGenerationGuard _listGuard = RequestGenerationGuard();
  QaTab _activeTab = QaTab.myQuestions;
  String? _selectedSubjectId;
  QaUnreadStatus _unread = const QaUnreadStatus();
  List<QaSubjectFilter> _subjects = const [];

  final List<QaItem> _items = [];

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
    final int token;
    if (reset) {
      token = _listGuard.next();
      setState(() {
        _loading = true;
        _loadingMore = false;
        _error = null;
        _pageNum = 1;
      });
    } else {
      if (_loading || _loadingMore || !_hasMore) return;
      token = _listGuard.current;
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
      if (!mounted || !_listGuard.isCurrent(token)) return;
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
      if (!mounted || !_listGuard.isCurrent(token)) return;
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

  void _updateItemLocally(String qaId, QaItem Function(QaItem) updater) {
    final idx = _items.indexWhere((e) => e.id == qaId);
    if (idx >= 0 && mounted) {
      setState(() {
        _items[idx] = updater(_items[idx]);
      });
    }
  }

  Future<void> _toggleCollect(QaItem item) async {
    final next = !item.isCollected;
    try {
      await ref.read(qingMeiApiProvider).studyQaToggleCollect(item.id, next);
      if (!mounted) return;
      _updateItemLocally(item.id, (e) => e.copyWith(isCollected: next));
      showQingMeiSnackBar(context, next ? '已收藏答疑' : '已取消收藏');
      if (!next && _activeTab == QaTab.collected) {
        setState(() => _items.removeWhere((e) => e.id == item.id));
      }
    } catch (e) {
      if (mounted) {
        showQingMeiSnackBar(context, '操作失败：$e', isError: true);
      }
    }
  }

  Future<void> _openAskModal(BusinessType biz) async {
    final subjects = _subjectsForBusiness(biz);
    final initialSubjectId = _selectedSubjectId ??
        (subjects.isNotEmpty ? subjects.first.subjectId : '');

    final created = await showAdaptiveDialogOrSheet<QaItem>(
      context: context,
      title: '提问 · ${biz.displayName}',
      builder: (ctx) => _QaAskModalBody(
        subjects: subjects,
        initialSubjectId: initialSubjectId,
        onSubmit: (subjectId, title, content) =>
            ref.read(qingMeiApiProvider).studyQaAsk(
                  QaAskRequest(
                    businessType: biz,
                    subjectId: subjectId,
                    title: title,
                    content: content,
                  ),
                ),
        onError: (msg) {
          if (mounted) showQingMeiSnackBar(context, msg, isError: true);
        },
      ),
    );

    if (created != null && mounted) {
      showQingMeiSnackBar(context, '提问已提交');
      setState(() => _activeTab = QaTab.myQuestions);
      await _loadItems(reset: true);
    }
  }

  Future<bool> _openModifyModal({
    required String qaId,
    required String? productId,
    required String initialText,
    List<String> initialIcons = const [],
    bool isFollowUp = false,
  }) async {
    final saved = await showAdaptiveDialogOrSheet<bool>(
      context: context,
      title: isFollowUp ? '编辑待回复追问' : '编辑原问',
      builder: (ctx) => _QaModifyModalBody(
        initialText: stripHtmlTags(initialText),
        onSubmit: (text) => ref.read(qingMeiApiProvider).studyQaModify(
              QaModifyRequest(
                qaId: qaId,
                productId: productId,
                content: text,
                iconList: initialIcons,
              ),
            ),
        onError: (msg) {
          if (mounted) showQingMeiSnackBar(context, msg, isError: true);
        },
      ),
    );
    if (saved == true && mounted) {
      showQingMeiSnackBar(context, '提问内容已更新');
      return true;
    }
    return false;
  }

  Future<bool> _openFollowUpOrReplyFlow(
    QaItem parent, {
    required bool isFollowUpMode,
  }) async {
    final api = ref.read(qingMeiApiProvider);
    try {
      final check = await api.studyQaUnansweredCheck(parent.id);
      if (!mounted) return false;
      if (check.qaClosed) {
        showQingMeiSnackBar(context, '该答疑已结束，无法继续追问或回复');
        return false;
      }
      if (check.hasUnanswered &&
          check.latestUnansweredId != null &&
          check.latestUnansweredId!.isNotEmpty) {
        return await _openModifyModal(
          qaId: check.latestUnansweredId!,
          productId: parent.productId,
          initialText: check.latestUnansweredText ?? parent.contentHtml,
          initialIcons: check.latestUnansweredIcons,
          isFollowUp: check.isFollowUp,
        );
      }
    } catch (_) {
      // Fall through to normal compose modal when pre-check isn't supported.
    }

    if (!mounted) return false;
    final label = isFollowUpMode ? '追问' : '回复';
    final sent = await showAdaptiveDialogOrSheet<bool>(
      context: context,
      title: isFollowUpMode ? '继续追问' : '回复答疑',
      builder: (ctx) => _QaFollowUpModalBody(
        parentTitle: parent.title,
        isFollowUpMode: isFollowUpMode,
        onSubmit: (text) async {
          final req = QaAnswerRequest(qaId: parent.id, content: text);
          if (isFollowUpMode) {
            await api.studyQaReplenishAsk(req, skuId: parent.skuId);
          } else {
            await api.studyQaAnswer(req, skuId: parent.skuId);
          }
        },
        onError: (msg) {
          if (mounted) showQingMeiSnackBar(context, msg, isError: true);
        },
      ),
    );
    if (sent == true && mounted) {
      showQingMeiSnackBar(context, '$label已发送');
      return true;
    }
    return false;
  }

  Future<bool> _openReviewModal(QaItem parent, QaAnswerItem answer) async {
    final api = ref.read(qingMeiApiProvider);
    QaReviewConfig config;
    try {
      config = await api.studyQaReviewConfig();
    } catch (e) {
      if (mounted) {
        showQingMeiSnackBar(context, '获取评价配置失败：$e', isError: true);
      }
      return false;
    }
    if (!mounted) return false;
    final dims = config.dimensions.isNotEmpty
        ? config.dimensions
        : const ['专业度', '响应速度', '解答清晰度'];

    final submitted = await showAdaptiveDialogOrSheet<bool>(
      context: context,
      title: '评价老师解答',
      builder: (ctx) => _QaReviewModalBody(
        description: config.description,
        dimensions: dims,
        onSubmit: (desc, scores) => api.studyQaSubmitReview(
          QaReviewSubmitRequest(
            answerId: answer.id,
            parentId: parent.id,
            configId: config.configId,
            teacherId: answer.teacherId,
            productId: parent.productId,
            businessType: ref.read(activeBusinessTypeProvider),
            desc: desc,
            dimensions: [
              for (final d in dims)
                QaReviewDimensionScore(key: d, value: scores[d] ?? 5),
            ],
          ),
        ),
        onError: (msg) {
          if (mounted) showQingMeiSnackBar(context, msg, isError: true);
        },
      ),
    );
    if (submitted == true && mounted) {
      showQingMeiSnackBar(context, '感谢您的评价');
      return true;
    }
    return false;
  }

  Future<bool> _openThankCloseModal(
    QaItem parent,
    List<String> presetMessages,
  ) async {
    final presets = presetMessages.isNotEmpty
        ? presetMessages
        : const ['感谢老师的细致解答！', '问题已经完全解决，谢谢老师！', '思路很清晰，非常受用！'];

    final closed = await showAdaptiveDialogOrSheet<bool>(
      context: context,
      title: '感谢并结束答疑',
      builder: (ctx) => _QaThankCloseModalBody(
        presets: presets,
        onSubmit: (texts) => ref.read(qingMeiApiProvider).studyQaThankClose(
              QaThankCloseRequest(
                qaId: parent.id,
                thankTexts: texts,
              ),
            ),
        onError: (msg) {
          if (mounted) showQingMeiSnackBar(context, msg, isError: true);
        },
      ),
    );
    if (closed == true && mounted) {
      showQingMeiSnackBar(context, '答疑已结束');
      return true;
    }
    return false;
  }

  Future<void> _openThreadDetail(QaItem item) async {
    final fontScale = ref.read(preferencesProvider).fontScale;
    final api = ref.read(qingMeiApiProvider);

    await showAdaptiveDialogOrSheet<void>(
      context: context,
      title: '答疑详情',
      maxDialogWidth: 680,
      builder: (ctx) => _QaThreadDetailModalBody(
        item: item,
        fontScale: fontScale,
        fetchDetail: () => api.studyQaDetail(
          item.id,
          productId: item.productId,
          skuId: item.skuId,
          pageNum: 1,
          pageSize: 50,
        ),
        onMarkRead: () {
          if (item.isUnread) {
            _updateItemLocally(item.id, (e) => e.copyWith(isUnread: false));
            _loadMeta();
          }
        },
        onToggleCollect: (next) async {
          await api.studyQaToggleCollect(item.id, next);
          _updateItemLocally(item.id, (e) => e.copyWith(isCollected: next));
          if (mounted) {
            showQingMeiSnackBar(context, next ? '已收藏答疑' : '已取消收藏');
          }
        },
        onOpenModify: (parent) async {
          final ok = await _openModifyModal(
            qaId: parent.id,
            productId: parent.productId,
            initialText: parent.contentHtml.isNotEmpty
                ? parent.contentHtml
                : parent.title,
            initialIcons: parent.iconList,
          );
          if (ok) await _loadItems(reset: true);
          return ok;
        },
        onOpenThankClose: (parent, thankMessages) async {
          final ok = await _openThankCloseModal(parent, thankMessages);
          if (ok) await _loadItems(reset: true);
          return ok;
        },
        onOpenReview: (parent, answer) => _openReviewModal(parent, answer),
        onOpenFollowUpOrReply: (parent, isFollowUpMode) async {
          final ok = await _openFollowUpOrReplyFlow(
            parent,
            isFollowUpMode: isFollowUpMode,
          );
          if (ok) await _loadItems(reset: true);
          return ok;
        },
        onError: (msg) {
          if (mounted) showQingMeiSnackBar(context, msg, isError: true);
        },
      ),
      actionsBuilder: (ctx) => [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('关闭'),
        ),
      ],
    );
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
                    return _QaCard(
                      item: item,
                      fontScale: fontScale,
                      onOpenDetail: () => _openThreadDetail(item),
                      onToggleCollect: () => _toggleCollect(item),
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
    required this.fontScale,
    required this.onOpenDetail,
    required this.onToggleCollect,
  });

  final QaItem item;
  final double fontScale;
  final VoidCallback onOpenDetail;
  final VoidCallback onToggleCollect;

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
      child: InkWell(
        onTap: onOpenDetail,
        borderRadius: BorderRadius.circular(20),
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Wrap(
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
                            color: item.isClosed
                                ? cs.surfaceContainerHighest
                                : (item.isResolved
                                    ? ext.successContainer
                                    : ext.warningContainer),
                            borderRadius: BorderRadius.circular(9),
                          ),
                          child: Text(
                            item.isClosed
                                ? '已结束'
                                : (item.isResolved ? '已回复' : '待解答'),
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: item.isClosed
                                  ? cs.onSurfaceVariant
                                  : (item.isResolved
                                      ? ext.success
                                      : ext.warning),
                            ),
                          ),
                        ),
                        if (item.isFeatured)
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 2),
                            decoration: BoxDecoration(
                              color: cs.tertiaryContainer,
                              borderRadius: BorderRadius.circular(9),
                            ),
                            child: Text(
                              '精选',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: cs.onTertiaryContainer,
                              ),
                            ),
                          ),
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
                  ),
                  IconButton(
                    tooltip: item.isCollected ? '取消收藏' : '收藏答疑',
                    visualDensity: VisualDensity.compact,
                    onPressed: onToggleCollect,
                    icon: Icon(
                      item.isCollected
                          ? Icons.bookmark_rounded
                          : Icons.bookmark_border_rounded,
                      size: 20,
                      color: item.isCollected
                          ? cs.primary
                          : cs.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                item.title,
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                      fontSize: 15.5 * fontScale,
                    ),
              ),
              if (preview.isNotEmpty) ...[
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
                  const Spacer(),
                  Text(
                    '查看对话 ›',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: cs.primary,
                    ),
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

class _AnswerThreadBubble extends StatelessWidget {
  const _AnswerThreadBubble({
    required this.answer,
    required this.fontScale,
    this.onRate,
  });

  final QaAnswerItem answer;
  final double fontScale;
  final VoidCallback? onRate;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ext = context.qmColors;
    final timeStr = formatTimestamp(answer.createdAt);

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: answer.isTeacher
            ? ext.surfaceContainer
            : cs.primaryContainer.withValues(alpha: 0.28),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: ext.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    CircleAvatar(
                      radius: 13,
                      backgroundColor: answer.isTeacher
                          ? cs.primaryContainer
                          : cs.secondaryContainer,
                      child: Icon(
                        answer.isTeacher
                            ? Icons.school_rounded
                            : Icons.person_rounded,
                        size: 15,
                        color: answer.isTeacher
                            ? cs.onPrimaryContainer
                            : cs.onSecondaryContainer,
                      ),
                    ),
                    Text(
                      answer.authorName.trim().isNotEmpty
                          ? answer.authorName
                          : (answer.isTeacher ? '老师' : '我'),
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (answer.isFollowUp)
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(
                          color: cs.tertiaryContainer,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          '追问',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: cs.onTertiaryContainer,
                          ),
                        ),
                      ),
                    if (answer.authorRole != null &&
                        answer.authorRole!.trim().isNotEmpty)
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 7, vertical: 2),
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
                    if (answer.isBest)
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(
                          color: ext.successContainer,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          '精选解答',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: ext.success,
                          ),
                        ),
                      ),
                    if (timeStr.isNotEmpty)
                      Text(
                        timeStr,
                        style: TextStyle(
                            fontSize: 11.5, color: cs.onSurfaceVariant),
                      ),
                  ],
                ),
              ),
              if (onRate != null)
                TextButton.icon(
                  onPressed: onRate,
                  icon: const Icon(Icons.star_outline_rounded, size: 16),
                  label: const Text('评价'),
                )
              else if (answer.isTeacher && answer.alreadyRated)
                Text(
                  '已评价',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: ext.success,
                    fontWeight: FontWeight.w600,
                  ),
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

class _QaAskModalBody extends StatefulWidget {
  const _QaAskModalBody({
    required this.subjects,
    required this.initialSubjectId,
    required this.onSubmit,
    required this.onError,
  });

  final List<QaSubjectFilter> subjects;
  final String initialSubjectId;
  final Future<QaItem> Function(String subjectId, String title, String content)
      onSubmit;
  final void Function(String message) onError;

  @override
  State<_QaAskModalBody> createState() => _QaAskModalBodyState();
}

class _QaAskModalBodyState extends State<_QaAskModalBody> {
  late String _selectedSubjectId;
  late final TextEditingController _subjectFallbackCtrl;
  final TextEditingController _titleCtrl = TextEditingController();
  final TextEditingController _contentCtrl = TextEditingController();
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    _selectedSubjectId = widget.initialSubjectId;
    _subjectFallbackCtrl = TextEditingController(text: _selectedSubjectId);
  }

  @override
  void dispose() {
    _subjectFallbackCtrl.dispose();
    _titleCtrl.dispose();
    _contentCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final title = _titleCtrl.text.trim();
    final content = _contentCtrl.text.trim();
    final subj = widget.subjects.isNotEmpty
        ? _selectedSubjectId
        : _subjectFallbackCtrl.text.trim();
    if (title.isEmpty) {
      widget.onError('请填写问题标题');
      return;
    }
    if (content.isEmpty) {
      widget.onError('请填写问题详情');
      return;
    }
    setState(() => _submitting = true);
    try {
      final item = await widget.onSubmit(subj, title, content);
      if (mounted) Navigator.of(context).pop(item);
    } catch (e) {
      if (mounted) setState(() => _submitting = false);
      widget.onError('提交失败：$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final subjects = widget.subjects;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (subjects.isNotEmpty) ...[
          DropdownButtonFormField<String>(
            initialValue: subjects.any((s) => s.subjectId == _selectedSubjectId)
                ? _selectedSubjectId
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
            onChanged: _submitting
                ? null
                : (v) {
                    if (v != null) setState(() => _selectedSubjectId = v);
                  },
          ),
        ] else ...[
          TextField(
            controller: _subjectFallbackCtrl,
            enabled: !_submitting,
            decoration: const InputDecoration(
              labelText: '学科（可选）',
              hintText: '如刑法、民法',
              prefixIcon: Icon(Icons.menu_book_rounded),
            ),
          ),
        ],
        const SizedBox(height: 12),
        TextField(
          controller: _titleCtrl,
          enabled: !_submitting,
          maxLength: 80,
          decoration: const InputDecoration(
            labelText: '标题',
            hintText: '简述问题',
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _contentCtrl,
          enabled: !_submitting,
          minLines: 4,
          maxLines: 8,
          decoration: const InputDecoration(
            labelText: '详情',
            hintText: '补充法条、题干或具体疑问',
            alignLabelWithHint: true,
          ),
        ),
        const SizedBox(height: 16),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            TextButton(
              onPressed: _submitting ? null : () => Navigator.of(context).pop(),
              child: const Text('取消'),
            ),
            const SizedBox(width: 10),
            FilledButton.icon(
              onPressed: _submitting ? null : _submit,
              icon: _submitting
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.send_rounded, size: 18),
              label: Text(_submitting ? '提交中...' : '提交'),
            ),
          ],
        ),
      ],
    );
  }
}

class _QaModifyModalBody extends StatefulWidget {
  const _QaModifyModalBody({
    required this.initialText,
    required this.onSubmit,
    required this.onError,
  });

  final String initialText;
  final Future<void> Function(String text) onSubmit;
  final void Function(String message) onError;

  @override
  State<_QaModifyModalBody> createState() => _QaModifyModalBodyState();
}

class _QaModifyModalBodyState extends State<_QaModifyModalBody> {
  late final TextEditingController _ctrl;
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.initialText);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final text = _ctrl.text.trim();
    if (text.isEmpty) {
      widget.onError('提问内容不能为空');
      return;
    }
    setState(() => _submitting = true);
    try {
      await widget.onSubmit(text);
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) setState(() => _submitting = false);
      widget.onError('保存失败：$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          '老师回复前可直接修改提问内容，修改后立即同步至教研端。',
          style: TextStyle(
            fontSize: 12.5,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _ctrl,
          enabled: !_submitting,
          minLines: 4,
          maxLines: 8,
          decoration: const InputDecoration(
            labelText: '提问内容',
            hintText: '修改您的具体法律问题或补充说明...',
            alignLabelWithHint: true,
          ),
        ),
        const SizedBox(height: 16),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            TextButton(
              onPressed:
                  _submitting ? null : () => Navigator.of(context).pop(false),
              child: const Text('取消'),
            ),
            const SizedBox(width: 10),
            FilledButton.icon(
              onPressed: _submitting ? null : _submit,
              icon: _submitting
                  ? const SizedBox(
                      width: 15,
                      height: 15,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.check_rounded, size: 17),
              label: Text(_submitting ? '保存中...' : '保存修改'),
            ),
          ],
        ),
      ],
    );
  }
}

class _QaFollowUpModalBody extends StatefulWidget {
  const _QaFollowUpModalBody({
    required this.parentTitle,
    required this.isFollowUpMode,
    required this.onSubmit,
    required this.onError,
  });

  final String parentTitle;
  final bool isFollowUpMode;
  final Future<void> Function(String text) onSubmit;
  final void Function(String message) onError;

  @override
  State<_QaFollowUpModalBody> createState() => _QaFollowUpModalBodyState();
}

class _QaFollowUpModalBodyState extends State<_QaFollowUpModalBody> {
  final TextEditingController _ctrl = TextEditingController();
  bool _submitting = false;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final label = widget.isFollowUpMode ? '追问' : '回复';
    final text = _ctrl.text.trim();
    if (text.isEmpty) {
      widget.onError('请输入$label内容');
      return;
    }
    setState(() => _submitting = true);
    try {
      await widget.onSubmit(text);
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) setState(() => _submitting = false);
      widget.onError('发送失败：$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final label = widget.isFollowUpMode ? '追问' : '回复';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          widget.parentTitle,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context)
              .textTheme
              .titleSmall
              ?.copyWith(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _ctrl,
          enabled: !_submitting,
          minLines: 4,
          maxLines: 8,
          decoration: InputDecoration(
            labelText: '$label内容',
            hintText:
                widget.isFollowUpMode ? '请补充您的追问细节...' : '写下您的回复内容...',
            alignLabelWithHint: true,
          ),
        ),
        const SizedBox(height: 16),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            TextButton(
              onPressed:
                  _submitting ? null : () => Navigator.of(context).pop(false),
              child: const Text('取消'),
            ),
            const SizedBox(width: 10),
            FilledButton.icon(
              onPressed: _submitting ? null : _submit,
              icon: _submitting
                  ? const SizedBox(
                      width: 15,
                      height: 15,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.send_rounded, size: 17),
              label: Text(_submitting ? '发送中...' : '发送$label'),
            ),
          ],
        ),
      ],
    );
  }
}

class _QaReviewModalBody extends StatefulWidget {
  const _QaReviewModalBody({
    required this.description,
    required this.dimensions,
    required this.onSubmit,
    required this.onError,
  });

  final String? description;
  final List<String> dimensions;
  final Future<void> Function(String desc, Map<String, int> scores) onSubmit;
  final void Function(String message) onError;

  @override
  State<_QaReviewModalBody> createState() => _QaReviewModalBodyState();
}

class _QaReviewModalBodyState extends State<_QaReviewModalBody> {
  final TextEditingController _descCtrl = TextEditingController();
  late final Map<String, int> _scores;
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    _scores = <String, int>{for (final d in widget.dimensions) d: 5};
  }

  @override
  void dispose() {
    _descCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() => _submitting = true);
    try {
      await widget.onSubmit(_descCtrl.text.trim(), _scores);
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) setState(() => _submitting = false);
      widget.onError('提交评价失败：$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.description != null && widget.description!.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(
              widget.description!,
              style: TextStyle(
                fontSize: 12.5,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        for (final dim in widget.dimensions)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              children: [
                SizedBox(
                  width: 96,
                  child: Text(
                    dim,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
                Expanded(
                  child: Row(
                    children: [
                      for (int star = 1; star <= 5; star++)
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.zero,
                          constraints:
                              const BoxConstraints(minWidth: 32, minHeight: 32),
                          onPressed: _submitting
                              ? null
                              : () => setState(() => _scores[dim] = star),
                          icon: Icon(
                            star <= (_scores[dim] ?? 5)
                                ? Icons.star_rounded
                                : Icons.star_border_rounded,
                            color: Colors.amber.shade700,
                            size: 22,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        const SizedBox(height: 10),
        TextField(
          controller: _descCtrl,
          enabled: !_submitting,
          minLines: 2,
          maxLines: 5,
          decoration: const InputDecoration(
            labelText: '补充评价（可选）',
            hintText: '对本次老师解答写下您的反馈...',
            alignLabelWithHint: true,
          ),
        ),
        const SizedBox(height: 16),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            TextButton(
              onPressed:
                  _submitting ? null : () => Navigator.of(context).pop(false),
              child: const Text('取消'),
            ),
            const SizedBox(width: 10),
            FilledButton.icon(
              onPressed: _submitting ? null : _submit,
              icon: _submitting
                  ? const SizedBox(
                      width: 15,
                      height: 15,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.rate_review_rounded, size: 17),
              label: Text(_submitting ? '提交中...' : '提交评价'),
            ),
          ],
        ),
      ],
    );
  }
}

class _QaThankCloseModalBody extends StatefulWidget {
  const _QaThankCloseModalBody({
    required this.presets,
    required this.onSubmit,
    required this.onError,
  });

  final List<String> presets;
  final Future<void> Function(List<String> thankTexts) onSubmit;
  final void Function(String message) onError;

  @override
  State<_QaThankCloseModalBody> createState() => _QaThankCloseModalBodyState();
}

class _QaThankCloseModalBodyState extends State<_QaThankCloseModalBody> {
  late final Set<String> _selected;
  final TextEditingController _customCtrl = TextEditingController();
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    _selected = <String>{widget.presets.first};
  }

  @override
  void dispose() {
    _customCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final msgs = <String>[
      ..._selected,
      if (_customCtrl.text.trim().isNotEmpty) _customCtrl.text.trim(),
    ];
    setState(() => _submitting = true);
    try {
      await widget.onSubmit(msgs.isEmpty ? [widget.presets.first] : msgs);
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) setState(() => _submitting = false);
      widget.onError('结束失败：$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          '结束答疑后将不再接收新的追问，可选择快捷感谢语送给老师：',
          style: TextStyle(
            fontSize: 12.5,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final msg in widget.presets)
              FilterChip(
                label: Text(msg),
                selected: _selected.contains(msg),
                onSelected: _submitting
                    ? null
                    : (on) {
                        setState(() {
                          if (on) {
                            _selected.add(msg);
                          } else {
                            _selected.remove(msg);
                          }
                        });
                      },
              ),
          ],
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _customCtrl,
          enabled: !_submitting,
          maxLines: 3,
          decoration: const InputDecoration(
            labelText: '自定义感谢语（可选）',
            hintText: '补充想对老师说的话...',
          ),
        ),
        const SizedBox(height: 16),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            TextButton(
              onPressed:
                  _submitting ? null : () => Navigator.of(context).pop(false),
              child: const Text('取消'),
            ),
            const SizedBox(width: 10),
            FilledButton.icon(
              onPressed: _submitting ? null : _submit,
              icon: _submitting
                  ? const SizedBox(
                      width: 15,
                      height: 15,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.done_all_rounded, size: 17),
              label: Text(_submitting ? '提交中...' : '感谢并结束'),
            ),
          ],
        ),
      ],
    );
  }
}

class _QaThreadDetailModalBody extends StatefulWidget {
  const _QaThreadDetailModalBody({
    required this.item,
    required this.fontScale,
    required this.fetchDetail,
    required this.onMarkRead,
    required this.onToggleCollect,
    required this.onOpenModify,
    required this.onOpenThankClose,
    required this.onOpenReview,
    required this.onOpenFollowUpOrReply,
    required this.onError,
  });

  final QaItem item;
  final double fontScale;
  final Future<QaThreadDetail> Function() fetchDetail;
  final VoidCallback onMarkRead;
  final Future<void> Function(bool nextCollected) onToggleCollect;
  final Future<bool> Function(QaItem parent) onOpenModify;
  final Future<bool> Function(QaItem parent, List<String> thankMessages)
      onOpenThankClose;
  final Future<bool> Function(QaItem parent, QaAnswerItem answer) onOpenReview;
  final Future<bool> Function(QaItem parent, bool isFollowUpMode)
      onOpenFollowUpOrReply;
  final void Function(String message) onError;

  @override
  State<_QaThreadDetailModalBody> createState() =>
      _QaThreadDetailModalBodyState();
}

class _QaThreadDetailModalBodyState extends State<_QaThreadDetailModalBody> {
  QaThreadDetail? _detail;
  bool _loading = true;
  Object? _loadErr;
  late bool _collected;

  @override
  void initState() {
    super.initState();
    _collected = widget.item.isCollected;
    _fetchDetail();
  }

  Future<void> _fetchDetail() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _loadErr = null;
    });
    try {
      final d = await widget.fetchDetail();
      if (!mounted) return;
      widget.onMarkRead();
      setState(() {
        _detail = d;
        _collected = d.parent.isCollected || _collected;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadErr = e;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ext = context.qmColors;
    final parent = _detail?.parent.id.isNotEmpty == true
        ? _detail!.parent
        : widget.item;
    final replies = _detail?.replies.isNotEmpty == true
        ? _detail!.replies
        : widget.item.answers;
    final isClosed = _detail?.isClosed ?? widget.item.isClosed;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                if (parent.subjectName?.isNotEmpty == true)
                  Chip(
                    label: Text(parent.subjectName!),
                    visualDensity: VisualDensity.compact,
                  ),
                Chip(
                  label: Text(
                    isClosed
                        ? '已结束'
                        : (parent.isResolved || replies.isNotEmpty
                            ? '已回复'
                            : '待解答'),
                  ),
                  visualDensity: VisualDensity.compact,
                ),
                if (parent.isFeatured)
                  Chip(
                    label: const Text('精选'),
                    avatar: const Icon(Icons.auto_awesome_rounded, size: 15),
                    visualDensity: VisualDensity.compact,
                  ),
              ],
            ),
            Wrap(
              spacing: 6,
              children: [
                IconButton.filledTonal(
                  tooltip: _collected ? '取消收藏' : '收藏答疑',
                  onPressed: () async {
                    final next = !_collected;
                    try {
                      await widget.onToggleCollect(next);
                      if (mounted) setState(() => _collected = next);
                    } catch (e) {
                      widget.onError('收藏操作失败：$e');
                    }
                  },
                  icon: Icon(
                    _collected
                        ? Icons.bookmark_rounded
                        : Icons.bookmark_border_rounded,
                    size: 19,
                  ),
                ),
                if (!isClosed)
                  OutlinedButton.icon(
                    onPressed: () async {
                      final ok = await widget.onOpenModify(parent);
                      if (ok && mounted) {
                        await _fetchDetail();
                      }
                    },
                    icon: const Icon(Icons.edit_note_rounded, size: 17),
                    label: const Text('编辑原问'),
                  ),
                if (!isClosed && replies.isNotEmpty)
                  OutlinedButton.icon(
                    onPressed: () async {
                      final ok = await widget.onOpenThankClose(
                        parent,
                        _detail?.thankMessages ?? const [],
                      );
                      if (ok && mounted) {
                        await _fetchDetail();
                      }
                    },
                    icon: const Icon(Icons.done_all_rounded, size: 17),
                    label: const Text('感谢并结束'),
                  ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 12),
        Text(
          parent.title,
          style: Theme.of(context)
              .textTheme
              .titleMedium
              ?.copyWith(fontWeight: FontWeight.w700),
        ),
        if (parent.contentHtml.trim().isNotEmpty) ...[
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: ext.surfacePaper,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: ext.borderSubtle),
            ),
            child: RichHtmlView(
              html: parent.contentHtml,
              fontSize: 14.5 * widget.fontScale,
            ),
          ),
        ],
        const SizedBox(height: 16),
        Row(
          children: [
            Text(
              '对话记录（${replies.length}）',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: cs.primary,
              ),
            ),
            const Spacer(),
            if (_loading)
              const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
          ],
        ),
        const SizedBox(height: 8),
        if (_loadErr != null && replies.isEmpty)
          Text(
            '加载详情失败：$_loadErr',
            style: TextStyle(color: cs.error, fontSize: 13),
          )
        else if (replies.isEmpty)
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: ext.surfaceContainer,
              borderRadius: BorderRadius.circular(14),
            ),
            child: const Text('老师尚未回复，您可随时编辑原问补充细节。'),
          )
        else
          for (int i = 0; i < replies.length; i++) ...[
            if (i > 0) const SizedBox(height: 10),
            _AnswerThreadBubble(
              answer: replies[i],
              fontScale: widget.fontScale,
              onRate: replies[i].isTeacher && replies[i].canRate
                  ? () async {
                      final ok = await widget.onOpenReview(parent, replies[i]);
                      if (ok && mounted) {
                        await _fetchDetail();
                      }
                    }
                  : null,
            ),
          ],
        if (!isClosed && (_detail?.showButton ?? true)) ...[
          const SizedBox(height: 16),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton.icon(
              onPressed: () async {
                final ok = await widget.onOpenFollowUpOrReply(
                  parent,
                  _detail?.isFollowUpMode ?? true,
                );
                if (ok && mounted) {
                  await _fetchDetail();
                }
              },
              icon: const Icon(Icons.reply_rounded, size: 18),
              label: Text(
                (_detail?.isFollowUpMode ?? true) ? '继续追问' : '回复答疑',
              ),
            ),
          ),
        ],
      ],
    );
  }
}
