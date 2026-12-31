import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/models/models.dart';
import '../../core/state/app_providers.dart';
import '../../core/theme/qingmei_theme.dart';
import '../../core/utils/formatters.dart';
import '../../widgets/adaptive_modal.dart';
import '../../widgets/rich_content.dart';
import '../../widgets/state_views.dart';

/// 课程配套「每日一题」页面（Material 3）：
/// - 课程头信息（课程名 / 班型）
/// - 今日一题卡片（已作答标记 / 参与人数 / 点击进入详情与作答）
/// - 往期题目分页列表
/// - 题目详情弹窗：禁言检查、提交作答、参考答案、我的作答、同学作答列表
class CourseDailyQuestionPage extends ConsumerStatefulWidget {
  const CourseDailyQuestionPage({
    super.key,
    required this.packageId,
    this.skuId,
    this.courseTitle,
  });

  final String packageId;
  final String? skuId;
  final String? courseTitle;

  @override
  ConsumerState<CourseDailyQuestionPage> createState() =>
      _CourseDailyQuestionPageState();
}

class _CourseDailyQuestionPageState
    extends ConsumerState<CourseDailyQuestionPage> {
  static const int _pageSize = 10;

  DailyQuestionCourseHeader? _header;
  DailyQuestionItem? _today;
  final List<DailyQuestionItem> _past = [];
  bool _loading = true;
  bool _loadingMore = false;
  Object? _error;
  int _pageNum = 1;
  bool _hasMore = false;

  @override
  void initState() {
    super.initState();
    Future.microtask(() => _load(reset: true));
  }

  Future<void> _load({required bool reset}) async {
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
      final res = await ref.read(qingMeiApiProvider).courseDailyQuestions(
            widget.packageId,
            skuId: widget.skuId,
            pageNum: targetPage,
            pageSize: _pageSize,
          );
      if (!mounted) return;
      setState(() {
        if (reset) {
          _header = res.header;
          _today = res.today;
          _past
            ..clear()
            ..addAll(res.past.records);
        } else {
          _past.addAll(res.past.records);
        }
        _pageNum = res.past.pageNum;
        _hasMore = res.past.hasMore;
        _loading = false;
        _loadingMore = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadingMore = false;
        if (reset) _error = e;
      });
      if (!reset) {
        showQingMeiSnackBar(context, '加载失败：$e', isError: true);
      }
    }
  }

  Future<void> _openQuestionDetail(DailyQuestionItem item) async {
    final api = ref.read(qingMeiApiProvider);
    final fontScale = ref.read(preferencesProvider).fontScale;
    final resolvedSku = _header?.skuId.isNotEmpty == true
        ? _header!.skuId
        : (widget.skuId ?? '');

    DailyQuestionDetail? detail;
    bool loading = true;
    Object? loadErr;
    bool submitting = false;
    final answerCtrl = TextEditingController();

    Future<void> fetchDetail(StateSetter setModalState) async {
      loading = true;
      loadErr = null;
      setModalState(() {});
      try {
        detail = await api.courseDailyQuestionDetail(
          item.id,
          productId: widget.packageId,
        );
        loading = false;
        setModalState(() {});
      } catch (e) {
        loadErr = e;
        loading = false;
        setModalState(() {});
      }
    }

    bool init = false;
    await showAdaptiveDialogOrSheet<void>(
      context: context,
      title: '每日一题详情',
      maxDialogWidth: 680,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          if (!init) {
            init = true;
            Future.microtask(() => fetchDetail(setModalState));
          }
          final cs = Theme.of(ctx).colorScheme;
          final ext = ctx.qmColors;
          final q = detail?.question ?? item;
          final answered = q.isAnswered || detail?.myAnswer != null;

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Chip(
                    label: Text(answered ? '已作答' : '未作答'),
                    visualDensity: VisualDensity.compact,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '${q.answerCount} 人已参与',
                    style:
                        TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant),
                  ),
                  const Spacer(),
                  if (q.questionTime != null)
                    Text(
                      formatTimestamp(q.questionTime),
                      style:
                          TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: ext.surfacePaper,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: ext.borderSubtle),
                ),
                child: RichHtmlView(
                  html: q.questionHtml,
                  fontSize: 14.5 * fontScale,
                ),
              ),
              if (loading) ...[
                const SizedBox(height: 18),
                const Center(child: CircularProgressIndicator()),
              ] else if (loadErr != null) ...[
                const SizedBox(height: 12),
                Text('加载详情失败：$loadErr', style: TextStyle(color: cs.error)),
              ] else ...[
                if (!answered) ...[
                  const SizedBox(height: 14),
                  if (detail?.isBanned == true)
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: cs.errorContainer,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        detail?.bannedMessage?.isNotEmpty == true
                            ? detail!.bannedMessage!
                            : '当前账号已被禁言，暂无法提交作答',
                        style: TextStyle(color: cs.onErrorContainer),
                      ),
                    )
                  else ...[
                    TextField(
                      controller: answerCtrl,
                      enabled: !submitting,
                      minLines: 4,
                      maxLines: 8,
                      decoration: const InputDecoration(
                        labelText: '写下您的解答思路',
                        hintText: '提交后即可解锁参考答案与同学作答...',
                        alignLabelWithHint: true,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Align(
                      alignment: Alignment.centerRight,
                      child: FilledButton.icon(
                        onPressed: submitting
                            ? null
                            : () async {
                                final text = answerCtrl.text.trim();
                                if (text.isEmpty) {
                                  showQingMeiSnackBar(context, '请先填写作答内容',
                                      isError: true);
                                  return;
                                }
                                submitting = true;
                                setModalState(() {});
                                try {
                                  await api.courseDailyQuestionSubmit(
                                    DailyQuestionSubmitRequest(
                                      questionId: q.id,
                                      productId: widget.packageId,
                                      skuId: resolvedSku,
                                      userAnswer: text,
                                    ),
                                  );
                                  submitting = false;
                                  if (mounted) {
                                    showQingMeiSnackBar(context, '作答提交成功');
                                  }
                                  await fetchDetail(setModalState);
                                  await _load(reset: true);
                                } catch (e) {
                                  submitting = false;
                                  setModalState(() {});
                                  if (mounted) {
                                    showQingMeiSnackBar(context, '提交失败：$e',
                                        isError: true);
                                  }
                                }
                              },
                        icon: submitting
                            ? const SizedBox(
                                width: 15,
                                height: 15,
                                child: CircularProgressIndicator(
                                    strokeWidth: 2),
                              )
                            : const Icon(Icons.send_rounded, size: 17),
                        label: Text(submitting ? '提交中...' : '提交作答'),
                      ),
                    ),
                  ],
                ] else ...[
                  if (q.referenceAnswerHtml?.trim().isNotEmpty == true) ...[
                    const SizedBox(height: 14),
                    Text(
                      '参考答案',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: ext.success,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: ext.successContainer.withValues(alpha: 0.45),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: RichHtmlView(
                        html: q.referenceAnswerHtml!,
                        fontSize: 14 * fontScale,
                      ),
                    ),
                  ],
                  if (detail?.myAnswer != null) ...[
                    const SizedBox(height: 14),
                    Text(
                      '我的作答',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: cs.primary,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: cs.primaryContainer.withValues(alpha: 0.3),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        detail!.myAnswer!.userAnswer,
                        style: TextStyle(fontSize: 14 * fontScale),
                      ),
                    ),
                  ],
                  if (detail != null && detail!.otherAnswers.isNotEmpty) ...[
                    const SizedBox(height: 14),
                    Text(
                      '同学作答（${detail!.otherAnswers.length}）',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 6),
                    for (final peer in detail!.otherAnswers)
                      Container(
                        margin: const EdgeInsets.only(bottom: 8),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: ext.surfaceContainer,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Text(
                                  peer.nickname,
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const Spacer(),
                                if (peer.answerTime != null)
                                  Text(
                                    formatTimestamp(peer.answerTime),
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      color: cs.onSurfaceVariant,
                                    ),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 5),
                            Text(
                              peer.userAnswer,
                              style: TextStyle(fontSize: 13.5 * fontScale),
                            ),
                          ],
                        ),
                      ),
                  ],
                ],
              ],
            ],
          );
        },
      ),
      actionsBuilder: (ctx) => [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('关闭'),
        ),
      ],
    );
    answerCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ext = context.qmColors;
    final width = MediaQuery.sizeOf(context).width;
    final isPhone = QingMeiBreakpoints.isPhone(width);
    final padH = isPhone ? 14.0 : 24.0;
    final title = _header?.productName.isNotEmpty == true
        ? _header!.productName
        : (widget.courseTitle ?? '课程每日一题');

    return RefreshIndicator(
      onRefresh: () => _load(reset: true),
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverPadding(
            padding: EdgeInsets.fromLTRB(padH, 16, padH, 12),
            sliver: SliverToBoxAdapter(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 960),
                  child: Row(
                    children: [
                      IconButton.outlined(
                        tooltip: '返回',
                        onPressed: () {
                          if (context.canPop()) {
                            context.pop();
                          } else {
                            context.go('/courses');
                          }
                        },
                        icon: const Icon(Icons.arrow_back_rounded, size: 19),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              '每日一题',
                              style: TextStyle(
                                fontSize: 19,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            Text(
                              [
                                title,
                                if (_header?.skuName?.isNotEmpty == true)
                                  _header!.skuName!,
                              ].join(' · '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12.5,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton.outlined(
                        tooltip: '刷新',
                        onPressed: _loading ? null : () => _load(reset: true),
                        icon: const Icon(Icons.refresh_rounded, size: 19),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (_loading)
            const SliverFillRemaining(
              hasScrollBody: false,
              child: QingMeiLoadingView(message: '加载每日一题...'),
            )
          else if (_error != null)
            SliverFillRemaining(
              hasScrollBody: false,
              child: QingMeiErrorView(
                error: _error!,
                onRetry: () => _load(reset: true),
              ),
            )
          else
            SliverPadding(
              padding: EdgeInsets.fromLTRB(padH, 4, padH, 32),
              sliver: SliverToBoxAdapter(
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 960),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (_today != null) ...[
                          QingMeiSectionCard(
                            padding: const EdgeInsets.all(18),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 10, vertical: 4),
                                      decoration: BoxDecoration(
                                        color: cs.primaryContainer,
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                      child: Text(
                                        '今日一题',
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w700,
                                          color: cs.onPrimaryContainer,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 9, vertical: 4),
                                      decoration: BoxDecoration(
                                        color: _today!.isAnswered
                                            ? ext.successContainer
                                            : ext.warningContainer,
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                      child: Text(
                                        _today!.isAnswered ? '已作答' : '待作答',
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                          color: _today!.isAnswered
                                              ? ext.success
                                              : ext.warning,
                                        ),
                                      ),
                                    ),
                                    const Spacer(),
                                    Text(
                                      '${_today!.answerCount} 人已作答',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: cs.onSurfaceVariant,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 12),
                                Text(
                                  stripHtmlTags(_today!.questionHtml),
                                  maxLines: 4,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context)
                                      .textTheme
                                      .bodyLarge
                                      ?.copyWith(fontWeight: FontWeight.w600),
                                ),
                                const SizedBox(height: 14),
                                Align(
                                  alignment: Alignment.centerRight,
                                  child: FilledButton.icon(
                                    onPressed: () =>
                                        _openQuestionDetail(_today!),
                                    icon: Icon(
                                      _today!.isAnswered
                                          ? Icons.visibility_rounded
                                          : Icons.edit_rounded,
                                      size: 18,
                                    ),
                                    label: Text(
                                        _today!.isAnswered ? '查看答案' : '立即作答'),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 18),
                        ],
                        Text(
                          '往期每日一题',
                          style: Theme.of(context)
                              .textTheme
                              .titleMedium
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 10),
                        if (_past.isEmpty)
                          const QingMeiEmptyView(
                            icon: Icons.quiz_outlined,
                            title: '暂无往期题目',
                          )
                        else ...[
                          for (final item in _past) ...[
                            QingMeiSectionCard(
                              padding: EdgeInsets.zero,
                              child: InkWell(
                                borderRadius: BorderRadius.circular(20),
                                onTap: () => _openQuestionDetail(item),
                                child: Padding(
                                  padding: const EdgeInsets.all(16),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          if (item.questionTime != null)
                                            Text(
                                              formatTimestamp(
                                                  item.questionTime),
                                              style: TextStyle(
                                                fontSize: 12,
                                                color: cs.onSurfaceVariant,
                                              ),
                                            ),
                                          const SizedBox(width: 8),
                                          Text(
                                            item.isAnswered ? '已作答' : '未作答',
                                            style: TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w600,
                                              color: item.isAnswered
                                                  ? ext.success
                                                  : ext.warning,
                                            ),
                                          ),
                                          const Spacer(),
                                          Text(
                                            '${item.answerCount} 人参与 ›',
                                            style: TextStyle(
                                              fontSize: 12,
                                              color: cs.primary,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 8),
                                      Text(
                                        stripHtmlTags(item.questionHtml),
                                        maxLines: 3,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 14.5,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 10),
                          ],
                          if (_hasMore)
                            Center(
                              child: OutlinedButton(
                                onPressed: _loadingMore
                                    ? null
                                    : () => _load(reset: false),
                                child: Text(_loadingMore ? '加载中...' : '加载更多'),
                              ),
                            ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
