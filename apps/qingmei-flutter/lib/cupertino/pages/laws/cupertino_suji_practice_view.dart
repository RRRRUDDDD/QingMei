import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/controllers/controllers.dart';
import '../../../core/models/models.dart';
import '../../../core/state/app_providers.dart';
import '../../../core/theme/cupertino_theme.dart';
import '../../widgets/cupertino_modal.dart';
import '../../widgets/cupertino_state_views.dart';
import '../../widgets/cupertino_toast.dart';

/// Pure Apple HIG Suji Shorthand Practice (`kindId=3`) view.
class CupertinoSujiPracticeView extends ConsumerStatefulWidget {
  const CupertinoSujiPracticeView({super.key});

  @override
  ConsumerState<CupertinoSujiPracticeView> createState() =>
      _CupertinoSujiPracticeViewState();
}

class _CupertinoSujiPracticeViewState
    extends ConsumerState<CupertinoSujiPracticeView> {
  final _overviewGuard = RequestGenerationGuard();
  SujiOverview? _overview;
  bool _loading = true;
  Object? _error;

  String? _expandedSubjectId;
  final Map<String, List<SujiCatalogItem>> _childrenCache = {};
  SujiQuestionSet? _activeSet;
  String? _activeQuestionTypeId;
  int _cardIdx = 0;
  final Map<String, String> _answers = {};
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    Future.microtask(_loadOverview);
  }

  @override
  void dispose() {
    _overviewGuard.invalidate();
    super.dispose();
  }

  Future<void> _loadOverview({bool clearCache = false}) async {
    final biz = ref.read(activeBusinessTypeProvider);
    final token = _overviewGuard.next();
    if (clearCache) {
      _childrenCache.clear();
      _expandedSubjectId = null;
      _activeSet = null;
      _answers.clear();
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final ov = await ref.read(qingMeiApiProvider).sujiOverview(biz);
      if (!mounted || !_overviewGuard.isCurrent(token)) return;
      setState(() {
        _overview = ov;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || !_overviewGuard.isCurrent(token)) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  Future<void> _toggleSubject(SujiCatalogItem subj) async {
    if (_expandedSubjectId == subj.id) {
      setState(() => _expandedSubjectId = null);
      return;
    }
    setState(() => _expandedSubjectId = subj.id);
    if (_childrenCache.containsKey(subj.id)) return;
    final qt = subj.questionTypeId ?? _overview?.questionTypeId ?? '';
    try {
      final kids = await ref
          .read(qingMeiApiProvider)
          .sujiChildren(ref.read(activeBusinessTypeProvider), subj.id, qt);
      if (!mounted) return;
      setState(() => _childrenCache[subj.id] = kids);
      if (kids.isEmpty) {
        await _startPractice(subj.id, questionTypeId: qt);
      }
    } catch (e) {
      if (mounted) showCupertinoToast(context, '加载章节失败：$e', isError: true);
    }
  }

  Future<void> _startPractice(
    String catalogId, {
    String? questionTypeId,
    String? mineType,
  }) async {
    final biz = ref.read(activeBusinessTypeProvider);
    final qt = questionTypeId ?? _overview?.questionTypeId;
    try {
      final qset = await ref.read(qingMeiApiProvider).sujiQuestionList(
            biz,
            catalogId,
            questionTypeId: qt,
            mineType: mineType,
          );
      if (!mounted) return;
      if (qset.cards.isEmpty) {
        showCupertinoToast(context, '当前章节暂无速记卡片');
        return;
      }
      setState(() {
        _activeSet = qset;
        _activeQuestionTypeId = qt;
        _cardIdx = 0;
        _answers.clear();
      });
    } catch (e) {
      if (mounted) showCupertinoToast(context, '加载速记失败：$e', isError: true);
    }
  }

  Future<void> _openMineModal(String mineType, String title) async {
    final biz = ref.read(activeBusinessTypeProvider);
    final qt = _overview?.questionTypeId;
    final picked = await showCupertinoAdaptiveModal<SujiCatalogItem>(
      context: context,
      title: title,
      builder: (ctx) => _SujiMineCatalogModalBody(
        fetch: () => ref
            .read(qingMeiApiProvider)
            .sujiMineCatalog(biz, mineType, questionTypeId: qt),
        onSelect: (item) => Navigator.of(ctx).pop(item),
      ),
      actionsBuilder: (ctx) => [
        CupertinoButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('关闭'),
        ),
      ],
    );
    if (picked != null && mounted) {
      await _startPractice(
        picked.id,
        questionTypeId: picked.questionTypeId ?? qt,
        mineType: mineType,
      );
    }
  }

  Future<void> _submitSet() async {
    final set = _activeSet;
    if (set == null || _submitting || _answers.isEmpty) return;
    setState(() => _submitting = true);
    try {
      final stats = await ref.read(qingMeiApiProvider).sujiSubmitAnswer(
            SujiSubmitRequest(
              sessionId: set.sessionId,
              catalogId: set.catalogId,
              questionTypeId: _activeQuestionTypeId,
              answerType: set.answerType,
              fullMark: set.fullMark,
              businessType: ref.read(activeBusinessTypeProvider),
              answers: [
                for (final c in set.cards)
                  if (_answers.containsKey(c.id))
                    SujiSubmitAnswerItem(
                      questionId: c.id,
                      kind: c.kind ?? 3,
                      userAnswer: _answers[c.id]!,
                      elapsedTime: 5,
                    ),
              ],
            ),
          );
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _activeSet = null;
      });
      showCupertinoToast(
        context,
        '已完成 ${stats.sumAnswerNum} 题 · 正确率 ${stats.accuracyPercent.toStringAsFixed(1)}%',
      );
      _loadOverview();
    } catch (e) {
      if (!mounted) return;
      setState(() => _submitting = false);
      showCupertinoToast(context, '提交失败：$e', isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<BusinessType>(activeBusinessTypeProvider, (prev, next) {
      if (prev != null && prev != next) {
        _loadOverview(clearCache: true);
      }
    });
    final p = context.qmCupertino;

    if (_activeSet != null) {
      final set = _activeSet!;
      final card = set.cards[_cardIdx.clamp(0, set.cards.length - 1)];
      final picked = _answers[card.id];
      final isCorrect = picked == card.correctCode;
      return SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                CupertinoButton(
                  padding: EdgeInsets.zero,
                  minimumSize: Size.zero,
                  onPressed: () => setState(() => _activeSet = null),
                  child: const Text('‹ 返回目录', style: TextStyle(fontSize: 13.5)),
                ),
                const Spacer(),
                Text(
                  '${_cardIdx + 1}/${set.cards.length}',
                  style: TextStyle(
                    fontSize: 13,
                    color: p.secondaryLabel,
                    decoration: TextDecoration.none,
                  ),
                ),
                const SizedBox(width: 10),
                CupertinoButton.filled(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 5,
                  ),
                  minimumSize: Size.zero,
                  onPressed: _submitting ? null : _submitSet,
                  child: Text(
                    _submitting ? '提交中...' : '交卷',
                    style: const TextStyle(fontSize: 12.5),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            CupertinoGroupedCard(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text.rich(
                    TextSpan(
                      style: TextStyle(
                        fontSize: 15,
                        height: 1.6,
                        color: p.label,
                        decoration: TextDecoration.none,
                      ),
                      children: card.questionSegments.isEmpty
                          ? [TextSpan(text: card.promptHtml)]
                          : [
                              for (final s in card.questionSegments)
                                TextSpan(
                                  text: s.text,
                                  style: s.isKeyword
                                      ? TextStyle(
                                          fontWeight: FontWeight.w700,
                                          color: p.accent,
                                        )
                                      : null,
                                ),
                            ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: CupertinoButton.tinted(
                          onPressed: () =>
                              setState(() => _answers[card.id] = '02'),
                          child: const Text('表述正确'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: CupertinoButton.tinted(
                          onPressed: () =>
                              setState(() => _answers[card.id] = '01'),
                          child: const Text('表述错误'),
                        ),
                      ),
                    ],
                  ),
                  if (picked != null) ...[
                    const SizedBox(height: 14),
                    Text(
                      isCorrect
                          ? '判断正确（标准答案：${card.correctCode == '02' ? '正确' : '错误'}）'
                          : '判断有误（标准答案：${card.correctCode == '02' ? '正确' : '错误'}）',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: isCorrect ? p.success : p.destructive,
                        decoration: TextDecoration.none,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      card.rightAnswerSegments.isEmpty
                          ? card.answerHtml
                          : card.rightAnswerSegments
                              .map((e) => e.text)
                              .join(),
                      style: TextStyle(
                        fontSize: 13.5,
                        color: p.secondaryLabel,
                        decoration: TextDecoration.none,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                CupertinoButton.tinted(
                  onPressed: _cardIdx > 0
                      ? () => setState(() => _cardIdx -= 1)
                      : null,
                  child: const Text('上一张'),
                ),
                CupertinoButton.tinted(
                  onPressed: _cardIdx < set.cards.length - 1
                      ? () => setState(() => _cardIdx += 1)
                      : null,
                  child: const Text('下一张'),
                ),
              ],
            ),
          ],
        ),
      );
    }

    if (_loading) return const CupertinoLoadingView();
    if (_error != null) {
      return CupertinoErrorView(error: _error!, onRetry: _loadOverview);
    }
    final ov = _overview ?? const SujiOverview();
    return ListView(
      children: [
        CupertinoGroupedCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '累计速记 ${ov.sumAnswerNum} 题 · 今日 ${ov.todayAnswerNum} 题 · 正确率 ${ov.accuracyPercent.toStringAsFixed(1)}%',
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: p.label,
                  decoration: TextDecoration.none,
                ),
              ),
              if (ov.lastPractice != null) ...[
                const SizedBox(height: 10),
                CupertinoButton.filled(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  onPressed: () => _startPractice(
                    ov.lastPractice!.catalogId,
                    questionTypeId: ov.lastPractice!.questionTypeId,
                  ),
                  child: Text(
                    '接着刷：${ov.lastPractice!.catalogName}',
                    style: const TextStyle(fontSize: 13.5),
                  ),
                ),
              ],
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: CupertinoButton.tinted(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      onPressed: () => _openMineModal('01', '速记错题'),
                      child: Text('错题 ${ov.faultNum}',
                          style: const TextStyle(fontSize: 12.5)),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: CupertinoButton.tinted(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      onPressed: () => _openMineModal('02', '速记收藏'),
                      child: Text('收藏 ${ov.collectNum}',
                          style: const TextStyle(fontSize: 12.5)),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: CupertinoButton.tinted(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      onPressed: () => _openMineModal('03', '速记笔记'),
                      child: Text('笔记 ${ov.noteNum}',
                          style: const TextStyle(fontSize: 12.5)),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        for (final subj in ov.catalogs) ...[
          CupertinoGroupedCard(
            padding: const EdgeInsets.all(13),
            onTap: () => _toggleSubject(subj),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        subj.title,
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w600,
                          color: p.label,
                          decoration: TextDecoration.none,
                        ),
                      ),
                    ),
                    Text(
                      '${subj.doneCount}/${subj.totalCount}',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: p.secondaryLabel,
                        decoration: TextDecoration.none,
                      ),
                    ),
                  ],
                ),
                if (_expandedSubjectId == subj.id) ...[
                  const SizedBox(height: 8),
                  for (final ch in (_childrenCache[subj.id] ?? subj.children))
                    CupertinoButton(
                      padding: const EdgeInsets.symmetric(vertical: 5),
                      minimumSize: Size.zero,
                      alignment: Alignment.centerLeft,
                      onPressed: () => _startPractice(
                        ch.id,
                        questionTypeId:
                            ch.questionTypeId ?? subj.questionTypeId,
                      ),
                      child: Text(
                        '${ch.title} (${ch.doneCount}/${ch.totalCount})',
                        style: const TextStyle(fontSize: 13.5),
                      ),
                    ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 8),
        ],
      ],
    );
  }
}

class _SujiMineCatalogModalBody extends StatefulWidget {
  const _SujiMineCatalogModalBody({
    required this.fetch,
    required this.onSelect,
  });

  final Future<List<SujiCatalogItem>> Function() fetch;
  final ValueChanged<SujiCatalogItem> onSelect;

  @override
  State<_SujiMineCatalogModalBody> createState() =>
      _SujiMineCatalogModalBodyState();
}

class _SujiMineCatalogModalBodyState extends State<_SujiMineCatalogModalBody> {
  List<SujiCatalogItem> _items = const [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final res = await widget.fetch();
      if (!mounted) return;
      setState(() {
        _items = res;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(child: CupertinoActivityIndicator());
    }
    if (_items.isEmpty) {
      return const Center(child: Text('暂无记录'));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final item in _items)
          CupertinoButton(
            alignment: Alignment.centerLeft,
            onPressed: () => widget.onSelect(item),
            child: Text('${item.title} (${item.totalCount} 题)'),
          ),
      ],
    );
  }
}
