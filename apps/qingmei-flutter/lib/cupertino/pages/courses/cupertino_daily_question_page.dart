import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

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

/// Pure Apple HIG Course Companion Daily Question (课程配套每日一题) page.
class CupertinoDailyQuestionPage extends ConsumerStatefulWidget {
  const CupertinoDailyQuestionPage({
    super.key,
    required this.packageId,
    this.skuId,
    this.courseTitle,
  });

  final String packageId;
  final String? skuId;
  final String? courseTitle;

  @override
  ConsumerState<CupertinoDailyQuestionPage> createState() =>
      _CupertinoDailyQuestionPageState();
}

class _CupertinoDailyQuestionPageState
    extends ConsumerState<CupertinoDailyQuestionPage> {
  final RequestGenerationGuard _guard = RequestGenerationGuard();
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

  @override
  void dispose() {
    _guard.invalidate();
    super.dispose();
  }

  Future<void> _load({required bool reset}) async {
    late final int token;
    late final int next;
    if (reset) {
      token = _guard.next();
      next = 1;
      setState(() {
        _loading = true;
        _loadingMore = false;
        _error = null;
        _pageNum = 1;
      });
    } else {
      if (_loading || _loadingMore || !_hasMore) return;
      token = _guard.current;
      next = _pageNum + 1;
      setState(() => _loadingMore = true);
    }

    try {
      final res = await ref.read(qingMeiApiProvider).courseDailyQuestions(
            widget.packageId,
            skuId: widget.skuId,
            pageNum: next,
            pageSize: 10,
          );
      if (!mounted || !_guard.isCurrent(token)) return;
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
      if (!mounted || !_guard.isCurrent(token)) return;
      if (reset) {
        setState(() {
          _error = e;
          _loading = false;
          _loadingMore = false;
        });
      } else {
        setState(() => _loadingMore = false);
        showCupertinoToast(context, '加载更多失败：$e', isError: true);
      }
    }
  }

  Future<void> _openQuestionDetail(DailyQuestionItem item) async {
    final api = ref.read(qingMeiApiProvider);
    final resolvedSku = _header?.skuId.isNotEmpty == true
        ? _header!.skuId
        : (widget.skuId ?? '');

    await showCupertinoAdaptiveModal<void>(
      context: context,
      title: '每日一题详情',
      maxDialogWidth: 640,
      builder: (ctx) => _DailyQuestionDetailModalBody(
        item: item,
        fetchDetail: () => api.courseDailyQuestionDetail(
          item.id,
          productId: widget.packageId,
        ),
        onSubmitAnswer: (questionId, text) async {
          await api.courseDailyQuestionSubmit(
            DailyQuestionSubmitRequest(
              questionId: questionId,
              productId: widget.packageId,
              skuId: resolvedSku,
              userAnswer: text,
            ),
          );
          if (mounted) {
            await _load(reset: true);
          }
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
    final p = context.qmCupertino;
    final width = MediaQuery.sizeOf(context).width;
    final isPhone = QingMeiBreakpoints.isPhone(width);
    final padH = isPhone ? 16.0 : 28.0;
    final subtitle = _header?.productName.isNotEmpty == true
        ? _header!.productName
        : (widget.courseTitle ?? '课程配套每日一题');

    return CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        CupertinoSliverRefreshControl(onRefresh: () => _load(reset: true)),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(padH, isPhone ? 12 : 22, padH, 0),
          sliver: SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    CupertinoButton(
                      padding: EdgeInsets.zero,
                      minimumSize: Size.zero,
                      onPressed: () {
                        if (context.canPop()) {
                          context.pop();
                        } else {
                          context.go('/courses');
                        }
                      },
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(CupertinoIcons.chevron_left,
                              size: 18, color: p.accent),
                          const Text('返回课程', style: TextStyle(fontSize: 14)),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                CupertinoPageHeader(
                  title: '每日一题',
                  subtitle: subtitle,
                  leadingIcon: CupertinoIcons.doc_text_fill,
                ),
                const SizedBox(height: 14),
                if (!_loading && _error == null && _today != null) ...[
                  CupertinoGroupedCard(
                    padding: const EdgeInsets.all(15),
                    onTap: () => _openQuestionDetail(_today!),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            CupertinoPillBadge(label: '今日一题', color: p.accent),
                            const SizedBox(width: 6),
                            CupertinoPillBadge(
                              label: _today!.isAnswered ? '已作答' : '待作答',
                              color:
                                  _today!.isAnswered ? p.success : p.warning,
                            ),
                            const Spacer(),
                            Text(
                              '${_today!.answerCount} 人参与',
                              style: TextStyle(
                                fontSize: 12,
                                color: p.secondaryLabel,
                                decoration: TextDecoration.none,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Text(
                          stripHtmlTags(_today!.questionHtml),
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w600,
                            color: p.label,
                            decoration: TextDecoration.none,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                ],
                if (!_loading && _error == null)
                  const CupertinoSectionHeader(title: '往期每日一题'),
              ],
            ),
          ),
        ),
        if (_loading)
          const SliverFillRemaining(
            hasScrollBody: false,
            child: CupertinoLoadingView(),
          )
        else if (_error != null)
          SliverFillRemaining(
            hasScrollBody: false,
            child: CupertinoErrorView(
              error: _error!,
              onRetry: () => _load(reset: true),
            ),
          )
        else if (_past.isEmpty)
          const SliverFillRemaining(
            hasScrollBody: false,
            child: CupertinoEmptyView(
              icon: CupertinoIcons.doc_text,
              title: '暂无往期题目',
            ),
          )
        else
          SliverPadding(
            padding: EdgeInsets.fromLTRB(padH, 0, padH, 32),
            sliver: SliverList.builder(
              itemCount: _past.length + (_hasMore ? 1 : 0),
              itemBuilder: (ctx, i) {
                if (i == _past.length) {
                  return Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Center(
                      child: CupertinoButton.tinted(
                        onPressed:
                            _loadingMore ? null : () => _load(reset: false),
                        child: _loadingMore
                            ? const CupertinoActivityIndicator(radius: 8)
                            : const Text('加载更多',
                                style: TextStyle(fontSize: 13.5)),
                      ),
                    ),
                  );
                }
                final item = _past[i];
                return Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: CupertinoGroupedCard(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    onTap: () => _openQuestionDetail(item),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                stripHtmlTags(item.questionHtml),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w500,
                                  color: p.label,
                                  decoration: TextDecoration.none,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '${formatTimestamp(item.questionTime)} · ${item.isAnswered ? '已作答' : '未作答'} · ${item.answerCount} 人参与',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: p.secondaryLabel,
                                  decoration: TextDecoration.none,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        const CupertinoListTileChevron(),
                      ],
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

class _DailyQuestionDetailModalBody extends StatefulWidget {
  const _DailyQuestionDetailModalBody({
    required this.item,
    required this.fetchDetail,
    required this.onSubmitAnswer,
  });

  final DailyQuestionItem item;
  final Future<DailyQuestionDetail> Function() fetchDetail;
  final Future<void> Function(String questionId, String userAnswer)
      onSubmitAnswer;

  @override
  State<_DailyQuestionDetailModalBody> createState() =>
      _DailyQuestionDetailModalBodyState();
}

class _DailyQuestionDetailModalBodyState
    extends State<_DailyQuestionDetailModalBody> {
  final _ctrl = TextEditingController();
  DailyQuestionDetail? _detail;
  bool _loading = true;
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    _fetch();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _fetch() async {
    if (!mounted) return;
    setState(() => _loading = true);
    try {
      final d = await widget.fetchDetail();
      if (!mounted) return;
      setState(() {
        _detail = d;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loading = false);
    }
  }

  Future<void> _submit(String questionId) async {
    final text = _ctrl.text.trim();
    if (text.isEmpty) {
      showCupertinoToast(context, '请填写作答内容', isError: true);
      return;
    }
    setState(() => _submitting = true);
    try {
      await widget.onSubmitAnswer(questionId, text);
      if (!mounted) return;
      showCupertinoToast(context, '已提交作答');
      setState(() => _submitting = false);
      await _fetch();
    } catch (e) {
      if (!mounted) return;
      setState(() => _submitting = false);
      showCupertinoToast(context, '提交失败：$e', isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.qmCupertino;
    final q = _detail?.question ?? widget.item;
    final answered = q.isAnswered || _detail?.myAnswer != null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            CupertinoPillBadge(
              label: answered ? '已作答' : '未作答',
              color: answered ? p.success : p.warning,
            ),
            const SizedBox(width: 8),
            Text(
              '${q.answerCount} 人参与',
              style: TextStyle(
                fontSize: 12,
                color: p.secondaryLabel,
                decoration: TextDecoration.none,
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        CupertinoRichHtmlView(html: q.questionHtml, fontSize: 14.5),
        const SizedBox(height: 12),
        if (_loading)
          const Center(child: CupertinoActivityIndicator())
        else if (!answered) ...[
          if (_detail?.isBanned == true)
            Text(
              _detail?.bannedMessage ?? '当前已被禁言',
              style: TextStyle(
                fontSize: 13,
                color: p.destructive,
                decoration: TextDecoration.none,
              ),
            )
          else ...[
            CupertinoTextField(
              controller: _ctrl,
              minLines: 4,
              maxLines: 8,
              placeholder: '写下您的解答，提交后查看参考答案与同学作答...',
              padding: const EdgeInsets.all(11),
            ),
            const SizedBox(height: 10),
            CupertinoButton.filled(
              padding: const EdgeInsets.symmetric(vertical: 10),
              onPressed: _submitting ? null : () => _submit(q.id),
              child: _submitting
                  ? const CupertinoActivityIndicator(
                      color: CupertinoColors.white,
                    )
                  : const Text('提交作答', style: TextStyle(fontSize: 14)),
            ),
          ],
        ] else ...[
          if (q.referenceAnswerHtml?.trim().isNotEmpty == true) ...[
            Text(
              '参考答案',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: p.success,
                decoration: TextDecoration.none,
              ),
            ),
            const SizedBox(height: 6),
            CupertinoRichHtmlView(
              html: q.referenceAnswerHtml!,
              fontSize: 14,
            ),
            const SizedBox(height: 12),
          ],
          if (_detail?.myAnswer != null) ...[
            Text(
              '我的作答',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: p.accent,
                decoration: TextDecoration.none,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              _detail!.myAnswer!.userAnswer,
              style: TextStyle(
                fontSize: 13.5,
                color: p.label,
                decoration: TextDecoration.none,
              ),
            ),
            const SizedBox(height: 12),
          ],
          if (_detail != null && _detail!.otherAnswers.isNotEmpty) ...[
            Text(
              '同学作答（${_detail!.otherAnswers.length}）',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: p.secondaryLabel,
                decoration: TextDecoration.none,
              ),
            ),
            const SizedBox(height: 6),
            for (final peer in _detail!.otherAnswers)
              Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: p.cardBg,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      peer.nickname,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: p.accent,
                        decoration: TextDecoration.none,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      peer.userAnswer,
                      style: TextStyle(
                        fontSize: 13,
                        color: p.label,
                        decoration: TextDecoration.none,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ],
      ],
    );
  }
}
