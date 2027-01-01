import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';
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

/// Pure Apple HIG Q&A (专业答疑) page with full interactive thread modal:
/// follow-up, reply, unanswered edit, collect toggle, multi-dimension review, and thank-and-close.
class CupertinoQaPage extends ConsumerStatefulWidget {
  const CupertinoQaPage({super.key});

  @override
  ConsumerState<CupertinoQaPage> createState() => _CupertinoQaPageState();
}

class _CupertinoQaPageState extends ConsumerState<CupertinoQaPage> {
  final PaginatedListController<QaItem> _listCtrl =
      PaginatedListController<QaItem>();
  final RequestGenerationGuard _metaGuard = RequestGenerationGuard();

  QaTab _tab = QaTab.myQuestions;
  List<QaSubjectFilter> _subjects = const [];
  QaUnreadStatus _unread = const QaUnreadStatus();
  String? _selectedSubjectId;

  @override
  void initState() {
    super.initState();
    Future.microtask(_loadInitial);
  }

  @override
  void dispose() {
    _metaGuard.invalidate();
    _listCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadInitial() async {
    await _loadMeta();
    await _load(reset: true);
  }

  Future<void> _loadMeta() async {
    final token = _metaGuard.next();
    final api = ref.read(qingMeiApiProvider);
    try {
      final res = await Future.wait([
        api.studyQaUnread(),
        api.studyQaSubjects(),
      ]);
      if (!mounted || !_metaGuard.isCurrent(token)) return;
      setState(() {
        _unread = res[0] as QaUnreadStatus;
        _subjects = res[1] as List<QaSubjectFilter>;
      });
    } catch (_) {}
  }

  Future<void> _load({required bool reset}) async {
    final api = ref.read(qingMeiApiProvider);
    final biz = ref.read(activeBusinessTypeProvider);
    final tab = _tab;
    final subjectId = _selectedSubjectId;
    await _listCtrl.load(
      reset: reset,
      fetcher: (pageNum) {
        if (tab == QaTab.collected) {
          return api.studyQaCollectList(biz, pageNum: pageNum, pageSize: 20);
        }
        return api.studyQaList(
          tab,
          businessType: biz,
          subjectId: subjectId,
          pageNum: pageNum,
          pageSize: 20,
        );
      },
      onLoadMoreError: (e) {
        if (mounted) showCupertinoToast(context, '加载更多失败：$e', isError: true);
      },
    );
  }

  void _updateItemLocally(String qaId, QaItem Function(QaItem) updater) {
    _listCtrl.updateItems(
      (current) => [
        for (final item in current)
          if (item.id == qaId) updater(item) else item,
      ],
    );
  }

  Future<void> _toggleCollect(QaItem item) async {
    final next = !item.isCollected;
    try {
      await ref.read(qingMeiApiProvider).studyQaToggleCollect(item.id, next);
      if (!mounted) return;
      if (!next && _tab == QaTab.collected) {
        _listCtrl.updateItems(
          (cur) => cur.where((e) => e.id != item.id).toList(),
          totalDelta: -1,
        );
      } else {
        _updateItemLocally(item.id, (e) => e.copyWith(isCollected: next));
      }
      showCupertinoToast(context, next ? '已收藏答疑' : '已取消收藏');
    } catch (e) {
      if (mounted) showCupertinoToast(context, '操作失败：$e', isError: true);
    }
  }

  Future<void> _openAskModal() async {
    final biz = ref.read(activeBusinessTypeProvider);
    final subs = _subjects.where((s) => s.businessType == biz).toList();
    final initialSubjectId =
        subs.isNotEmpty ? subs.first.subjectId : (_selectedSubjectId ?? '');

    final created = await showCupertinoAdaptiveModal<QaItem>(
      context: context,
      title: '向老师提问',
      builder: (ctx) => _QaAskModalBody(
        subjects: subs,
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
      ),
    );
    if (created != null && mounted) {
      _listCtrl.updateItems(
        (cur) => [created, ...cur],
        totalDelta: 1,
      );
      showCupertinoToast(context, '提问已提交');
    }
  }

  Future<bool> _openModifyModal({
    required String qaId,
    required String? productId,
    required String initialText,
    List<String> initialIcons = const [],
    bool isFollowUp = false,
  }) async {
    final saved = await showCupertinoAdaptiveModal<bool>(
      context: context,
      title: isFollowUp ? '编辑待回复追问' : '编辑原问',
      builder: (ctx) => _QaTextSubmitModalBody(
        initialText: stripHtmlTags(initialText),
        placeholder: '修改提问内容...',
        emptyHint: '内容不能为空',
        submitLabel: '保存',
        onSubmit: (text) => ref.read(qingMeiApiProvider).studyQaModify(
              QaModifyRequest(
                qaId: qaId,
                productId: productId,
                content: text,
                iconList: initialIcons,
              ),
            ),
      ),
    );
    if (saved == true && mounted) {
      showCupertinoToast(context, '提问内容已更新');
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
        showCupertinoToast(context, '该答疑已结束');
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
    } catch (_) {}

    if (!mounted) return false;
    final label = isFollowUpMode ? '追问' : '回复';
    final sent = await showCupertinoAdaptiveModal<bool>(
      context: context,
      title: isFollowUpMode ? '继续追问' : '回复答疑',
      builder: (ctx) => _QaTextSubmitModalBody(
        initialText: '',
        placeholder: '输入$label内容...',
        emptyHint: '请输入$label内容',
        submitLabel: '发送$label',
        onSubmit: (text) {
          final req = QaAnswerRequest(qaId: parent.id, content: text);
          if (isFollowUpMode) {
            return api.studyQaReplenishAsk(req, skuId: parent.skuId);
          }
          return api.studyQaAnswer(req, skuId: parent.skuId);
        },
      ),
    );
    if (sent == true && mounted) {
      showCupertinoToast(context, '$label已发送');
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
      if (mounted) showCupertinoToast(context, '加载评价配置失败：$e', isError: true);
      return false;
    }
    if (!mounted) return false;
    final dims = config.dimensions.isNotEmpty
        ? config.dimensions
        : const ['专业度', '响应速度', '解答清晰度'];
    final biz = ref.read(activeBusinessTypeProvider);

    final ok = await showCupertinoAdaptiveModal<bool>(
      context: context,
      title: '评价老师解答',
      builder: (ctx) => _QaReviewModalBody(
        dimensions: dims,
        onSubmit: (scores, desc) => api.studyQaSubmitReview(
          QaReviewSubmitRequest(
            answerId: answer.id,
            parentId: parent.id,
            configId: config.configId,
            teacherId: answer.teacherId,
            productId: parent.productId,
            businessType: biz,
            desc: desc,
            dimensions: [
              for (final d in dims)
                QaReviewDimensionScore(key: d, value: scores[d] ?? 5),
            ],
          ),
        ),
      ),
    );
    if (ok == true && mounted) {
      showCupertinoToast(context, '评价已提交');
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
        : const ['感谢老师的细致解答！', '问题已经解决，谢谢老师！'];

    final ok = await showCupertinoAdaptiveModal<bool>(
      context: context,
      title: '感谢并结束答疑',
      builder: (ctx) => _QaThankCloseModalBody(
        presets: presets,
        onSubmit: (texts) => ref.read(qingMeiApiProvider).studyQaThankClose(
              QaThankCloseRequest(
                qaId: parent.id,
                thankTexts: texts.isEmpty ? [presets.first] : texts,
              ),
            ),
      ),
    );
    if (ok == true && mounted) {
      showCupertinoToast(context, '答疑已结束');
      return true;
    }
    return false;
  }

  Future<void> _openThreadDetail(QaItem item) async {
    final api = ref.read(qingMeiApiProvider);
    await showCupertinoAdaptiveModal<void>(
      context: context,
      title: '答疑详情',
      maxDialogWidth: 640,
      builder: (ctx) => _QaThreadDetailModalBody(
        item: item,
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
        },
        onModify: (parent) async {
          final ok = await _openModifyModal(
            qaId: parent.id,
            productId: parent.productId,
            initialText: parent.contentHtml.isNotEmpty
                ? parent.contentHtml
                : parent.title,
            initialIcons: parent.iconList,
          );
          if (ok && mounted) await _load(reset: true);
          return ok;
        },
        onThankClose: (parent, presets) async {
          final ok = await _openThankCloseModal(parent, presets);
          if (ok && mounted) await _load(reset: true);
          return ok;
        },
        onReview: _openReviewModal,
        onFollowUpOrReply: (parent, isFollowUpMode) async {
          final ok = await _openFollowUpOrReplyFlow(
            parent,
            isFollowUpMode: isFollowUpMode,
          );
          if (ok && mounted) await _load(reset: true);
          return ok;
        },
      ),
      actionsBuilder: (ctx) => [
        CupertinoButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('关闭'),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<BusinessType>(activeBusinessTypeProvider, (prev, next) {
      if (prev != null && prev != next) {
        setState(() => _selectedSubjectId = null);
        _loadInitial();
      }
    });
    final biz = ref.watch(activeBusinessTypeProvider);
    final p = context.qmCupertino;
    final width = MediaQuery.sizeOf(context).width;
    final isPhone = QingMeiBreakpoints.isPhone(width);
    final padH = isPhone ? 16.0 : 28.0;
    final subs = _subjects.where((s) => s.businessType == biz).toList();
    final visibleSubs = subs.isNotEmpty ? subs : _subjects;

    return ListenableBuilder(
      listenable: _listCtrl,
      builder: (context, _) {
        final state = _listCtrl.state;
        return CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            CupertinoSliverRefreshControl(
              onRefresh: () async {
                await Future.wait([_loadMeta(), _load(reset: true)]);
              },
            ),
            SliverPadding(
              padding: EdgeInsets.fromLTRB(padH, isPhone ? 12 : 22, padH, 0),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (!isPhone) ...[
                      CupertinoPageHeader(
                        title: '专业答疑',
                        subtitle: _unread.hasUnread && _unread.unreadCount > 0
                            ? '${_unread.unreadCount} 条未读回复'
                            : '向专业教研老师提问、追问与评价',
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
                                child: Text('我的提问',
                                    style: TextStyle(fontSize: 13)),
                              ),
                              QaTab.myAnswers: Padding(
                                padding: EdgeInsets.symmetric(vertical: 6),
                                child:
                                    Text('已回复', style: TextStyle(fontSize: 13)),
                              ),
                              QaTab.collected: Padding(
                                padding: EdgeInsets.symmetric(vertical: 6),
                                child:
                                    Text('收藏', style: TextStyle(fontSize: 13)),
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
                    if (visibleSubs.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            _SubjectPill(
                              label: '全部学科',
                              selected: _selectedSubjectId == null,
                              onTap: () {
                                if (_selectedSubjectId != null) {
                                  setState(() => _selectedSubjectId = null);
                                  _load(reset: true);
                                }
                              },
                            ),
                            const SizedBox(width: 6),
                            for (final s in visibleSubs) ...[
                              _SubjectPill(
                                label: s.subjectName,
                                selected: _selectedSubjectId == s.subjectId,
                                onTap: () {
                                  final next = _selectedSubjectId == s.subjectId
                                      ? null
                                      : s.subjectId;
                                  setState(() => _selectedSubjectId = next);
                                  _load(reset: true);
                                },
                              ),
                              const SizedBox(width: 6),
                            ],
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: 14),
                  ],
                ),
              ),
            ),
            if (state.loading)
              const SliverFillRemaining(
                hasScrollBody: false,
                child: CupertinoLoadingView(),
              )
            else if (state.error != null)
              SliverFillRemaining(
                hasScrollBody: false,
                child: CupertinoErrorView(
                  error: state.error!,
                  onRetry: () => _load(reset: true),
                ),
              )
            else if (state.items.isEmpty)
              const SliverFillRemaining(
                hasScrollBody: false,
                child: CupertinoEmptyView(
                  icon: CupertinoIcons.chat_bubble_2,
                  title: '暂无答疑记录',
                ),
              )
            else
              SliverPadding(
                padding: EdgeInsets.fromLTRB(padH, 0, padH, 32),
                sliver: SliverList.builder(
                  itemCount: state.items.length + (state.hasMore ? 1 : 0),
                  itemBuilder: (ctx, index) {
                    if (index == state.items.length) {
                      return Center(
                        child: CupertinoButton.tinted(
                          onPressed: state.loadingMore
                              ? null
                              : () => _load(reset: false),
                          child: state.loadingMore
                              ? const CupertinoActivityIndicator(radius: 8)
                              : const Text('加载更多',
                                  style: TextStyle(fontSize: 13.5)),
                        ),
                      );
                    }
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: _buildQaCard(state.items[index], p),
                    );
                  },
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _buildQaCard(QaItem item, QingMeiCupertinoPalette p) {
    final replyCount =
        item.replyCount > 0 ? item.replyCount : item.answers.length;
    return CupertinoGroupedCard(
      padding: const EdgeInsets.all(14),
      onTap: () => _openThreadDetail(item),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (item.isUnread) ...[
                Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    color: p.destructive,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 6),
              ],
              if (item.subjectName?.isNotEmpty == true) ...[
                CupertinoPillBadge(label: item.subjectName!, color: p.accent),
                const SizedBox(width: 6),
              ],
              CupertinoPillBadge(
                label: item.isClosed
                    ? '已结束'
                    : (item.isResolved ? '已回复 ($replyCount)' : '待回复'),
                color: item.isClosed
                    ? p.secondaryLabel
                    : (item.isResolved ? p.success : p.warning),
              ),
              const Spacer(),
              GestureDetector(
                onTap: () => _toggleCollect(item),
                child: Icon(
                  item.isCollected
                      ? CupertinoIcons.bookmark_fill
                      : CupertinoIcons.bookmark,
                  size: 17,
                  color: item.isCollected ? p.accent : p.tertiaryLabel,
                ),
              ),
              const SizedBox(width: 8),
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
          if (item.contentHtml.trim().isNotEmpty) ...[
            const SizedBox(height: 5),
            Text(
              stripHtmlTags(item.contentHtml),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                color: p.secondaryLabel,
                decoration: TextDecoration.none,
              ),
            ),
          ],
          const SizedBox(height: 8),
          Row(
            children: [
              Text(
                '$replyCount 条回复',
                style: TextStyle(
                  fontSize: 12,
                  color: p.secondaryLabel,
                  decoration: TextDecoration.none,
                ),
              ),
              const Spacer(),
              Text(
                '查看详情 ›',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: p.accent,
                  decoration: TextDecoration.none,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _QaThreadDetailModalBody extends StatefulWidget {
  const _QaThreadDetailModalBody({
    required this.item,
    required this.fetchDetail,
    required this.onMarkRead,
    required this.onToggleCollect,
    required this.onModify,
    required this.onThankClose,
    required this.onReview,
    required this.onFollowUpOrReply,
  });

  final QaItem item;
  final Future<QaThreadDetail> Function() fetchDetail;
  final VoidCallback onMarkRead;
  final Future<void> Function(bool next) onToggleCollect;
  final Future<bool> Function(QaItem parent) onModify;
  final Future<bool> Function(QaItem parent, List<String> presets) onThankClose;
  final Future<bool> Function(QaItem parent, QaAnswerItem answer) onReview;
  final Future<bool> Function(QaItem parent, bool isFollowUpMode)
      onFollowUpOrReply;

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
    final p = context.qmCupertino;
    final parent = _detail?.parent.id.isNotEmpty == true
        ? _detail!.parent
        : widget.item;
    final replies = _detail?.replies.isNotEmpty == true
        ? _detail!.replies
        : widget.item.answers;
    final isClosed = _detail?.isClosed ?? widget.item.isClosed;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (parent.subjectName?.isNotEmpty == true)
              CupertinoPillBadge(label: parent.subjectName!, color: p.accent),
            CupertinoPillBadge(
              label: isClosed
                  ? '已结束'
                  : (replies.isNotEmpty ? '已回复' : '待回复'),
              color: isClosed
                  ? p.secondaryLabel
                  : (replies.isNotEmpty ? p.success : p.warning),
            ),
            CupertinoButton(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              minimumSize: Size.zero,
              onPressed: () async {
                final next = !_collected;
                try {
                  await widget.onToggleCollect(next);
                  if (!mounted) return;
                  setState(() => _collected = next);
                } catch (e) {
                  if (context.mounted) {
                    showCupertinoToast(context, '操作失败：$e', isError: true);
                  }
                }
              },
              child: Icon(
                _collected
                    ? CupertinoIcons.bookmark_fill
                    : CupertinoIcons.bookmark,
                size: 18,
                color: _collected ? p.accent : p.secondaryLabel,
              ),
            ),
            if (!isClosed)
              CupertinoButton.tinted(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                minimumSize: Size.zero,
                onPressed: () async {
                  final ok = await widget.onModify(parent);
                  if (ok && mounted) await _fetchDetail();
                },
                child: const Text('编辑原问', style: TextStyle(fontSize: 12)),
              ),
            if (!isClosed && replies.isNotEmpty)
              CupertinoButton.tinted(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                minimumSize: Size.zero,
                onPressed: () async {
                  final ok = await widget.onThankClose(
                    parent,
                    _detail?.thankMessages ?? const [],
                  );
                  if (ok && mounted) await _fetchDetail();
                },
                child: const Text('感谢并结束', style: TextStyle(fontSize: 12)),
              ),
          ],
        ),
        const SizedBox(height: 10),
        Text(
          parent.title,
          style: TextStyle(
            fontSize: 15.5,
            fontWeight: FontWeight.w600,
            color: p.label,
            decoration: TextDecoration.none,
          ),
        ),
        if (parent.contentHtml.trim().isNotEmpty) ...[
          const SizedBox(height: 8),
          CupertinoRichHtmlView(html: parent.contentHtml, fontSize: 14),
        ],
        const SizedBox(height: 14),
        Row(
          children: [
            Text(
              '对话记录（${replies.length}）',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: p.accent,
                decoration: TextDecoration.none,
              ),
            ),
            const Spacer(),
            if (_loading) const CupertinoActivityIndicator(radius: 8),
          ],
        ),
        const SizedBox(height: 8),
        if (_loadErr != null && replies.isEmpty)
          Text(
            '加载失败：$_loadErr',
            style: TextStyle(
              fontSize: 13,
              color: p.destructive,
              decoration: TextDecoration.none,
            ),
          )
        else if (replies.isEmpty)
          Text(
            '等待老师解答中...',
            style: TextStyle(
              fontSize: 13,
              color: p.secondaryLabel,
              decoration: TextDecoration.none,
            ),
          )
        else
          for (final ans in replies) ...[
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(11),
              decoration: BoxDecoration(
                color: p.cardBg,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: p.separator,
                  width: QingMeiCupertinoMetrics.hairline,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${ans.authorName}${ans.authorRole != null ? ' · ${ans.authorRole}' : ''}${ans.isFollowUp ? ' · 追问' : ''}',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: ans.isTeacher ? p.accent : p.label,
                            decoration: TextDecoration.none,
                          ),
                        ),
                      ),
                      if (ans.isTeacher && ans.canRate)
                        CupertinoButton(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          minimumSize: Size.zero,
                          onPressed: () async {
                            final ok = await widget.onReview(parent, ans);
                            if (ok && mounted) await _fetchDetail();
                          },
                          child: const Text('评价',
                              style: TextStyle(fontSize: 12)),
                        )
                      else if (ans.isTeacher && ans.alreadyRated)
                        Text(
                          '已评价',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: p.success,
                            decoration: TextDecoration.none,
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 5),
                  CupertinoRichHtmlView(html: ans.contentHtml, fontSize: 13.5),
                ],
              ),
            ),
          ],
        if (!isClosed && (_detail?.showButton ?? true)) ...[
          const SizedBox(height: 10),
          CupertinoButton.filled(
            padding: const EdgeInsets.symmetric(vertical: 10),
            onPressed: () async {
              final ok = await widget.onFollowUpOrReply(
                parent,
                _detail?.isFollowUpMode ?? true,
              );
              if (ok && mounted) await _fetchDetail();
            },
            child: Text(
              (_detail?.isFollowUpMode ?? true) ? '继续追问' : '回复答疑',
              style: const TextStyle(fontSize: 14),
            ),
          ),
        ],
      ],
    );
  }
}

class _QaAskModalBody extends StatefulWidget {
  const _QaAskModalBody({
    required this.subjects,
    required this.initialSubjectId,
    required this.onSubmit,
  });

  final List<QaSubjectFilter> subjects;
  final String initialSubjectId;
  final Future<QaItem> Function(String subjectId, String title, String content)
      onSubmit;

  @override
  State<_QaAskModalBody> createState() => _QaAskModalBodyState();
}

class _QaAskModalBodyState extends State<_QaAskModalBody> {
  late String _subjectId;
  final _titleCtrl = TextEditingController();
  final _contentCtrl = TextEditingController();
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    _subjectId = widget.initialSubjectId;
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _contentCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final title = _titleCtrl.text.trim();
    final content = _contentCtrl.text.trim();
    if (title.isEmpty || content.isEmpty) {
      showCupertinoToast(context, '请填写标题和内容', isError: true);
      return;
    }
    setState(() => _submitting = true);
    try {
      final created = await widget.onSubmit(_subjectId, title, content);
      if (!mounted) return;
      Navigator.of(context).pop(created);
    } catch (e) {
      if (!mounted) return;
      setState(() => _submitting = false);
      showCupertinoToast(context, '提交失败：$e', isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.qmCupertino;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.subjects.isNotEmpty) ...[
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              for (final s in widget.subjects)
                GestureDetector(
                  onTap: () => setState(() => _subjectId = s.subjectId),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: _subjectId == s.subjectId
                          ? p.accent
                          : p.tertiaryFill,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      s.subjectName,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: _subjectId == s.subjectId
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
          controller: _titleCtrl,
          placeholder: '问题标题',
          padding: const EdgeInsets.all(11),
        ),
        const SizedBox(height: 10),
        CupertinoTextField(
          controller: _contentCtrl,
          minLines: 4,
          maxLines: 8,
          placeholder: '详细描述你的法律疑问或题干...',
          padding: const EdgeInsets.all(11),
        ),
        const SizedBox(height: 16),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            CupertinoButton(
              onPressed: _submitting ? null : () => Navigator.of(context).pop(),
              child: const Text('取消'),
            ),
            const SizedBox(width: 8),
            CupertinoButton.filled(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              onPressed: _submitting ? null : _submit,
              child: _submitting
                  ? const CupertinoActivityIndicator(
                      color: CupertinoColors.white,
                    )
                  : const Text('提交提问', style: TextStyle(fontSize: 14)),
            ),
          ],
        ),
      ],
    );
  }
}

class _QaTextSubmitModalBody extends StatefulWidget {
  const _QaTextSubmitModalBody({
    required this.initialText,
    required this.placeholder,
    required this.emptyHint,
    required this.submitLabel,
    required this.onSubmit,
  });

  final String initialText;
  final String placeholder;
  final String emptyHint;
  final String submitLabel;
  final Future<void> Function(String text) onSubmit;

  @override
  State<_QaTextSubmitModalBody> createState() => _QaTextSubmitModalBodyState();
}

class _QaTextSubmitModalBodyState extends State<_QaTextSubmitModalBody> {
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
      showCupertinoToast(context, widget.emptyHint, isError: true);
      return;
    }
    setState(() => _submitting = true);
    try {
      await widget.onSubmit(text);
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _submitting = false);
      showCupertinoToast(context, '操作失败：$e', isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CupertinoTextField(
          controller: _ctrl,
          minLines: 4,
          maxLines: 8,
          placeholder: widget.placeholder,
          padding: const EdgeInsets.all(11),
        ),
        const SizedBox(height: 16),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            CupertinoButton(
              onPressed:
                  _submitting ? null : () => Navigator.of(context).pop(false),
              child: const Text('取消'),
            ),
            const SizedBox(width: 8),
            CupertinoButton.filled(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              onPressed: _submitting ? null : _submit,
              child: _submitting
                  ? const CupertinoActivityIndicator(
                      color: CupertinoColors.white,
                    )
                  : Text(widget.submitLabel,
                      style: const TextStyle(fontSize: 14)),
            ),
          ],
        ),
      ],
    );
  }
}

class _QaReviewModalBody extends StatefulWidget {
  const _QaReviewModalBody({
    required this.dimensions,
    required this.onSubmit,
  });

  final List<String> dimensions;
  final Future<void> Function(Map<String, int> scores, String desc) onSubmit;

  @override
  State<_QaReviewModalBody> createState() => _QaReviewModalBodyState();
}

class _QaReviewModalBodyState extends State<_QaReviewModalBody> {
  late final Map<String, int> _scores;
  final _descCtrl = TextEditingController();
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    _scores = {for (final d in widget.dimensions) d: 5};
  }

  @override
  void dispose() {
    _descCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() => _submitting = true);
    try {
      await widget.onSubmit(_scores, _descCtrl.text.trim());
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _submitting = false);
      showCupertinoToast(context, '提交失败：$e', isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.qmCupertino;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final d in widget.dimensions)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(
              children: [
                SizedBox(
                  width: 88,
                  child: Text(
                    d,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: p.label,
                      decoration: TextDecoration.none,
                    ),
                  ),
                ),
                for (int star = 1; star <= 5; star++)
                  GestureDetector(
                    onTap: () => setState(() => _scores[d] = star),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 3),
                      child: Icon(
                        star <= (_scores[d] ?? 5)
                            ? CupertinoIcons.star_fill
                            : CupertinoIcons.star,
                        size: 20,
                        color: p.warning,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        const SizedBox(height: 10),
        CupertinoTextField(
          controller: _descCtrl,
          minLines: 2,
          maxLines: 4,
          placeholder: '补充评价（可选）',
          padding: const EdgeInsets.all(10),
        ),
        const SizedBox(height: 16),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            CupertinoButton(
              onPressed:
                  _submitting ? null : () => Navigator.of(context).pop(false),
              child: const Text('取消'),
            ),
            const SizedBox(width: 8),
            CupertinoButton.filled(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              onPressed: _submitting ? null : _submit,
              child: _submitting
                  ? const CupertinoActivityIndicator(
                      color: CupertinoColors.white,
                    )
                  : const Text('提交评价', style: TextStyle(fontSize: 14)),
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
  });

  final List<String> presets;
  final Future<void> Function(List<String> texts) onSubmit;

  @override
  State<_QaThankCloseModalBody> createState() => _QaThankCloseModalBodyState();
}

class _QaThankCloseModalBodyState extends State<_QaThankCloseModalBody> {
  late final Set<String> _selected;
  final _customCtrl = TextEditingController();
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    _selected = {widget.presets.first};
  }

  @override
  void dispose() {
    _customCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() => _submitting = true);
    final texts = [
      ..._selected,
      if (_customCtrl.text.trim().isNotEmpty) _customCtrl.text.trim(),
    ];
    try {
      await widget.onSubmit(texts);
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _submitting = false);
      showCupertinoToast(context, '提交失败：$e', isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.qmCupertino;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            for (final msg in widget.presets)
              GestureDetector(
                onTap: () => setState(() {
                  if (!_selected.remove(msg)) _selected.add(msg);
                }),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: _selected.contains(msg) ? p.accent : p.tertiaryFill,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    msg,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: _selected.contains(msg)
                          ? CupertinoColors.white
                          : p.label,
                      decoration: TextDecoration.none,
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 10),
        CupertinoTextField(
          controller: _customCtrl,
          maxLines: 3,
          placeholder: '自定义感谢语（可选）',
          padding: const EdgeInsets.all(10),
        ),
        const SizedBox(height: 16),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            CupertinoButton(
              onPressed:
                  _submitting ? null : () => Navigator.of(context).pop(false),
              child: const Text('取消'),
            ),
            const SizedBox(width: 8),
            CupertinoButton.filled(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              onPressed: _submitting ? null : _submit,
              child: _submitting
                  ? const CupertinoActivityIndicator(
                      color: CupertinoColors.white,
                    )
                  : const Text('确认结束', style: TextStyle(fontSize: 14)),
            ),
          ],
        ),
      ],
    );
  }
}

class _SubjectPill extends StatelessWidget {
  const _SubjectPill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.qmCupertino;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
        decoration: BoxDecoration(
          color: selected ? p.accent : p.tertiaryFill,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
            color: selected ? CupertinoColors.white : p.label,
            decoration: TextDecoration.none,
          ),
        ),
      ),
    );
  }
}
