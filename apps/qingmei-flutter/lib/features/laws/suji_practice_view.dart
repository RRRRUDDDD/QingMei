import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/controllers/controllers.dart';
import '../../core/models/models.dart';
import '../../core/state/app_providers.dart';
import '../../core/theme/qingmei_theme.dart';
import '../../widgets/adaptive_modal.dart';
import '../../widgets/state_views.dart';

/// 速记刷题体系（`kindId=3`）视图（Material 3）：
/// - 顶部速记概览（累计刷题、今日刷题、正确率）+ 接着上次刷
/// - 速记错题 / 收藏 / 笔记三大个人题本入口
/// - 两级目录选择（科目 -> 章节），支持重刷确认与交卷完成统计
/// - 交互式对/错（`02`/`01`）速记卡片：关键词高亮、考点路径频次、个人/全站统计、收藏与笔记
class SujiPracticeView extends ConsumerStatefulWidget {
  const SujiPracticeView({super.key});

  @override
  ConsumerState<SujiPracticeView> createState() => _SujiPracticeViewState();
}

class _SujiPracticeViewState extends ConsumerState<SujiPracticeView> {
  final RequestGenerationGuard _overviewGuard = RequestGenerationGuard();
  SujiOverview? _overview;
  bool _loading = true;
  Object? _error;

  String? _expandedSubjectId;
  final Map<String, List<SujiCatalogItem>> _childrenCache = {};
  final Set<String> _loadingChildrenIds = {};

  // Active runner state (null = browsing catalog)
  SujiQuestionSet? _activeSet;
  String? _activeQuestionTypeId;
  String? _activeMineType;
  int _cardIdx = 0;
  final Map<String, String> _selectedAnswers = {};
  final Map<String, int> _elapsedByCard = {};
  DateTime _cardStartedAt = DateTime.now();
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    Future.microtask(_loadOverview);
  }

  Future<void> _loadOverview() async {
    final token = _overviewGuard.next();
    final biz = ref.read(activeBusinessTypeProvider);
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
    if (!subj.hasChildren && subj.children.isEmpty && qt.isEmpty) {
      await _startPractice(subj.id, questionTypeId: qt);
      return;
    }
    setState(() => _loadingChildrenIds.add(subj.id));
    try {
      final biz = ref.read(activeBusinessTypeProvider);
      final kids = await ref
          .read(qingMeiApiProvider)
          .sujiChildren(biz, subj.id, qt);
      if (!mounted) return;
      setState(() {
        _childrenCache[subj.id] = kids;
        _loadingChildrenIds.remove(subj.id);
      });
      if (kids.isEmpty) {
        await _startPractice(subj.id, questionTypeId: qt);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _loadingChildrenIds.remove(subj.id));
      showQingMeiSnackBar(context, '加载章节失败：$e', isError: true);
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
      if (qset.canRestartPop && mineType == null && qt != null && qt.isNotEmpty) {
        final restart = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('继续或重新速记'),
            content: Text(
              qset.restartPopMsg?.isNotEmpty == true
                  ? qset.restartPopMsg!
                  : '本节已有历史速记记录，是否清空进度重新开始？',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('继续当前'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(ctx).pop(true),
                child: const Text('重新开始'),
              ),
            ],
          ),
        );
        if (restart == true && mounted) {
          await ref
              .read(qingMeiApiProvider)
              .sujiRestartCatalog(biz, catalogId, qt);
          await _startPractice(catalogId, questionTypeId: qt);
          return;
        }
      }
      if (!mounted) return;
      if (qset.cards.isEmpty) {
        showQingMeiSnackBar(context, '当前章节暂无速记卡片');
        return;
      }
      setState(() {
        _activeSet = qset;
        _activeQuestionTypeId = qt;
        _activeMineType = mineType;
        _cardIdx = 0;
        _selectedAnswers.clear();
        _elapsedByCard.clear();
        _cardStartedAt = DateTime.now();
      });
    } catch (e) {
      if (mounted) showQingMeiSnackBar(context, '加载速记题失败：$e', isError: true);
    }
  }

  Future<void> _openMineModal(String mineType, String title) async {
    final biz = ref.read(activeBusinessTypeProvider);
    final qt = _overview?.questionTypeId;
    List<SujiCatalogItem> list = const [];
    bool loading = true;
    Object? err;

    Future<void> fetch(BuildContext modalCtx, StateSetter setModal) async {
      loading = true;
      err = null;
      if (modalCtx.mounted) setModal(() {});
      try {
        list = await ref.read(qingMeiApiProvider).sujiMineCatalog(
              biz,
              mineType,
              questionTypeId: qt,
            );
      } catch (e) {
        err = e;
      }
      loading = false;
      if (modalCtx.mounted) setModal(() {});
    }

    bool init = false;
    await showAdaptiveDialogOrSheet<void>(
      context: context,
      title: title,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) {
          if (!init) {
            init = true;
            Future.microtask(() {
              if (ctx.mounted) fetch(ctx, setModal);
            });
          }
          if (loading) {
            return const Padding(
              padding: EdgeInsets.symmetric(vertical: 28),
              child: Center(child: CircularProgressIndicator()),
            );
          }
          if (err != null) {
            return Text('加载失败：$err');
          }
          if (list.isEmpty) {
            return const Padding(
              padding: EdgeInsets.symmetric(vertical: 20),
              child: Center(child: Text('暂无速记记录')),
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final item in list)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(item.title),
                  subtitle: Text('共 ${item.totalCount} 题'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () {
                    Navigator.of(ctx).pop();
                    _startPractice(
                      item.id,
                      questionTypeId: item.questionTypeId ?? qt,
                      mineType: mineType,
                    );
                  },
                ),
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
  }

  void _pickAnswer(SujiCardItem card, String code) {
    final elapsed = DateTime.now().difference(_cardStartedAt).inSeconds.clamp(1, 3600);
    setState(() {
      _selectedAnswers[card.id] = code;
      _elapsedByCard[card.id] = elapsed;
    });
  }

  Future<void> _toggleFavorite(SujiCardItem card) async {
    final next = !card.isCollected;
    try {
      await ref.read(qingMeiApiProvider).pbToggleFavorite(
            card.id,
            next,
            businessType: ref.read(activeBusinessTypeProvider),
            questionTypeId: _activeQuestionTypeId ?? card.questionTypeId,
            kindId: 3,
          );
      if (!mounted || _activeSet == null) return;
      setState(() {
        _activeSet = SujiQuestionSet(
          sessionId: _activeSet!.sessionId,
          answerType: _activeSet!.answerType,
          catalogId: _activeSet!.catalogId,
          catalogName: _activeSet!.catalogName,
          fullMark: _activeSet!.fullMark,
          cards: [
            for (final c in _activeSet!.cards)
              if (c.id == card.id) c.copyWith(isCollected: next) else c,
          ],
        );
      });
      showQingMeiSnackBar(context, next ? '已收藏速记卡' : '已取消收藏');
    } catch (e) {
      if (mounted) showQingMeiSnackBar(context, '收藏失败：$e', isError: true);
    }
  }

  Future<void> _editNote(SujiCardItem card) async {
    final saved = await showAdaptiveDialogOrSheet<String>(
      context: context,
      title: '速记笔记',
      builder: (ctx) => _SujiNoteModalBody(initialText: card.noteValue ?? ''),
    );
    if (saved == null || !mounted) return;
    try {
      await ref.read(qingMeiApiProvider).pbSaveNote(
            SaveQuestionNoteRequest(questionId: card.id, content: saved),
            businessType: ref.read(activeBusinessTypeProvider),
            catalogId: card.catalogId,
            kindId: 3,
            answerId: _activeSet?.sessionId,
            isUpdate: (card.noteValue?.isNotEmpty ?? false),
          );
      if (!mounted || _activeSet == null) return;
      setState(() {
        _activeSet = SujiQuestionSet(
          sessionId: _activeSet!.sessionId,
          answerType: _activeSet!.answerType,
          catalogId: _activeSet!.catalogId,
          catalogName: _activeSet!.catalogName,
          fullMark: _activeSet!.fullMark,
          cards: [
            for (final c in _activeSet!.cards)
              if (c.id == card.id) c.copyWith(noteValue: saved) else c,
          ],
        );
      });
      showQingMeiSnackBar(context, '笔记已保存');
    } catch (e) {
      if (mounted) showQingMeiSnackBar(context, '保存失败：$e', isError: true);
    }
  }

  Future<void> _submitSet() async {
    final set = _activeSet;
    if (set == null || _submitting) return;
    if (_selectedAnswers.isEmpty) {
      showQingMeiSnackBar(context, '请至少作答一题再提交', isError: true);
      return;
    }
    setState(() => _submitting = true);
    try {
      final biz = ref.read(activeBusinessTypeProvider);
      final answers = [
        for (final c in set.cards)
          if (_selectedAnswers.containsKey(c.id))
            SujiSubmitAnswerItem(
              questionId: c.id,
              kind: c.kind ?? 3,
              userAnswer: _selectedAnswers[c.id]!,
              elapsedTime: _elapsedByCard[c.id] ?? 3,
            ),
      ];
      final stats = await ref.read(qingMeiApiProvider).sujiSubmitAnswer(
            SujiSubmitRequest(
              sessionId: set.sessionId,
              catalogId: set.catalogId,
              questionTypeId: _activeQuestionTypeId,
              answerType: set.answerType,
              fullMark: set.fullMark,
              businessType: biz,
              answers: answers,
            ),
          );
      if (!mounted) return;
      setState(() => _submitting = false);
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('速记完成统计'),
          content: Text(
            '${stats.catalogName ?? set.catalogName}\n已刷题数：${stats.sumAnswerNum} 题\n正确率：${stats.accuracyPercent.toStringAsFixed(1)}%\n累计用时：${stats.elapsedTime} 秒',
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('返回目录'),
            ),
          ],
        ),
      );
      if (!mounted) return;
      setState(() => _activeSet = null);
      _loadOverview();
    } catch (e) {
      if (!mounted) return;
      setState(() => _submitting = false);
      showQingMeiSnackBar(context, '提交失败：$e', isError: true);
    }
  }

  Widget _buildSegmentsText(
    List<SujiKeywordSegment> segments,
    String fallback,
    ColorScheme cs,
  ) {
    if (segments.isEmpty) {
      return Text(fallback, style: const TextStyle(fontSize: 15, height: 1.6));
    }
    return Text.rich(
      TextSpan(
        style: TextStyle(fontSize: 15, height: 1.65, color: cs.onSurface),
        children: [
          for (final seg in segments)
            TextSpan(
              text: seg.text,
              style: seg.isKeyword
                  ? TextStyle(
                      fontWeight: FontWeight.w800,
                      color: cs.primary,
                      backgroundColor:
                          cs.primaryContainer.withValues(alpha: 0.55),
                    )
                  : null,
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<BusinessType>(activeBusinessTypeProvider, (prev, next) {
      if (prev != null && prev != next) {
        setState(() {
          _expandedSubjectId = null;
          _childrenCache.clear();
          _loadingChildrenIds.clear();
          _activeSet = null;
        });
        _loadOverview();
      }
    });
    ref.watch(activeBusinessTypeProvider);
    final cs = Theme.of(context).colorScheme;
    final ext = context.qmColors;

    if (_activeSet != null) {
      final set = _activeSet!;
      final card = set.cards[_cardIdx.clamp(0, set.cards.length - 1)];
      final picked = _selectedAnswers[card.id];
      final revealed = picked != null;
      final isCorrect = picked == card.correctCode;

      return SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                OutlinedButton.icon(
                  onPressed: () => setState(() => _activeSet = null),
                  icon: const Icon(Icons.arrow_back_rounded, size: 17),
                  label: const Text('返回目录'),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '${set.catalogName} (${_cardIdx + 1}/${set.cards.length})',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 15, fontWeight: FontWeight.w700),
                  ),
                ),
                if (_activeMineType == null)
                  FilledButton.icon(
                    onPressed: _submitting ? null : _submitSet,
                    icon: const Icon(Icons.check_circle_outline_rounded,
                        size: 17),
                    label: Text(_submitting ? '提交中...' : '交卷统计'),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            QingMeiSectionCard(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      if (card.testingCentreOne?.isNotEmpty == true)
                        Chip(
                          label: Text(card.testingCentreOne!),
                          visualDensity: VisualDensity.compact,
                        ),
                      if (card.testingCentreTwo?.isNotEmpty == true) ...[
                        const SizedBox(width: 6),
                        Chip(
                          label: Text(card.testingCentreTwo!),
                          visualDensity: VisualDensity.compact,
                        ),
                      ],
                      const Spacer(),
                      IconButton(
                        tooltip: card.isCollected ? '取消收藏' : '收藏',
                        onPressed: () => _toggleFavorite(card),
                        icon: Icon(
                          card.isCollected
                              ? Icons.bookmark_rounded
                              : Icons.bookmark_border_rounded,
                          color: card.isCollected ? cs.primary : null,
                        ),
                      ),
                      IconButton(
                        tooltip: '记笔记',
                        onPressed: () => _editNote(card),
                        icon: Icon(
                          card.noteValue?.isNotEmpty == true
                              ? Icons.edit_note_rounded
                              : Icons.note_add_outlined,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  _buildSegmentsText(card.questionSegments, card.promptHtml, cs),
                  const SizedBox(height: 18),
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.tonalIcon(
                          onPressed: () => _pickAnswer(card, '02'),
                          style: FilledButton.styleFrom(
                            backgroundColor: picked == '02'
                                ? ext.successContainer
                                : null,
                          ),
                          icon: const Icon(Icons.check_rounded),
                          label: const Text('表述正确'),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: FilledButton.tonalIcon(
                          onPressed: () => _pickAnswer(card, '01'),
                          style: FilledButton.styleFrom(
                            backgroundColor: picked == '01'
                                ? cs.errorContainer
                                : null,
                          ),
                          icon: const Icon(Icons.close_rounded),
                          label: const Text('表述错误'),
                        ),
                      ),
                    ],
                  ),
                  if (revealed) ...[
                    const SizedBox(height: 16),
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: isCorrect
                            ? ext.successContainer.withValues(alpha: 0.45)
                            : cs.errorContainer.withValues(alpha: 0.45),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            isCorrect
                                ? '判断正确！标准答案：${card.correctCode == '02' ? '正确' : '错误'}'
                                : '判断有误，标准答案：${card.correctCode == '02' ? '正确' : '错误'}',
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              color: isCorrect ? ext.success : cs.error,
                            ),
                          ),
                          const SizedBox(height: 8),
                          _buildSegmentsText(
                            card.rightAnswerSegments,
                            card.answerHtml,
                            cs,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            '我已做 ${card.userAnswerCount} 次 · 全站 ${card.globalAnswerCount} 次（正确率 ${card.globalAccuracyPercent.toStringAsFixed(1)}%）',
                            style: TextStyle(
                              fontSize: 12,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                          if (card.testingCentres.isNotEmpty) ...[
                            const SizedBox(height: 6),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: [
                                for (final tc in card.testingCentres)
                                  Chip(
                                    label: Text(
                                      '${tc.name}${tc.frequency != null ? ' · ${tc.frequency}次考频' : ''}',
                                      style: const TextStyle(fontSize: 11.5),
                                    ),
                                    visualDensity: VisualDensity.compact,
                                  ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                  if (card.noteValue?.isNotEmpty == true) ...[
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: ext.surfaceContainer,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        '我的笔记：${card.noteValue!}',
                        style: const TextStyle(fontSize: 13),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 14),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                OutlinedButton.icon(
                  onPressed: _cardIdx > 0
                      ? () => setState(() {
                            _cardIdx -= 1;
                            _cardStartedAt = DateTime.now();
                          })
                      : null,
                  icon: const Icon(Icons.chevron_left_rounded),
                  label: const Text('上一张'),
                ),
                OutlinedButton.icon(
                  onPressed: _cardIdx < set.cards.length - 1
                      ? () => setState(() {
                            _cardIdx += 1;
                            _cardStartedAt = DateTime.now();
                          })
                      : null,
                  icon: const Icon(Icons.chevron_right_rounded),
                  label: const Text('下一张'),
                ),
              ],
            ),
          ],
        ),
      );
    }

    if (_loading) {
      return const QingMeiLoadingView(message: '加载速记刷题概览...');
    }
    if (_error != null) {
      return QingMeiErrorView(error: _error!, onRetry: _loadOverview);
    }
    final ov = _overview ?? const SujiOverview();
    return RefreshIndicator(
      onRefresh: _loadOverview,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          QingMeiSectionCard(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    _MetricBox(label: '累计速记', value: '${ov.sumAnswerNum} 题'),
                    _MetricBox(label: '今日速记', value: '${ov.todayAnswerNum} 题'),
                    _MetricBox(
                      label: '正确率',
                      value: '${ov.accuracyPercent.toStringAsFixed(1)}%',
                    ),
                  ],
                ),
                if (ov.lastPractice != null) ...[
                  const SizedBox(height: 12),
                  FilledButton.tonalIcon(
                    onPressed: () => _startPractice(
                      ov.lastPractice!.catalogId,
                      questionTypeId: ov.lastPractice!.questionTypeId,
                    ),
                    icon: const Icon(Icons.play_arrow_rounded),
                    label: Text(
                      '接着刷：${ov.lastPractice!.catalogName} (${ov.lastPractice!.doneCount}/${ov.lastPractice!.totalCount})',
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => _openMineModal('01', '速记错题'),
                        child: Text('错题 (${ov.faultNum})'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => _openMineModal('02', '速记收藏'),
                        child: Text('收藏 (${ov.collectNum})'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => _openMineModal('03', '速记笔记'),
                        child: Text('笔记 (${ov.noteNum})'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          if (ov.catalogs.isEmpty)
            const QingMeiEmptyView(
              icon: Icons.bolt_rounded,
              title: '当前考试暂无速记章节',
            )
          else
            for (final subj in ov.catalogs) ...[
              QingMeiSectionCard(
                padding: EdgeInsets.zero,
                child: Column(
                  children: [
                    ListTile(
                      title: Text(
                        subj.title,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      subtitle: Text('已刷 ${subj.doneCount}/${subj.totalCount} 题'),
                      trailing: _loadingChildrenIds.contains(subj.id)
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : Icon(
                              _expandedSubjectId == subj.id
                                  ? Icons.expand_less_rounded
                                  : Icons.expand_more_rounded,
                            ),
                      onTap: () => _toggleSubject(subj),
                    ),
                    if (_expandedSubjectId == subj.id) ...[
                      const Divider(height: 1),
                      for (final ch in (_childrenCache[subj.id] ?? subj.children))
                        ListTile(
                          dense: true,
                          contentPadding:
                              const EdgeInsets.symmetric(horizontal: 20),
                          title: Text(ch.title),
                          subtitle: Text('已刷 ${ch.doneCount}/${ch.totalCount} 题'),
                          trailing: FilledButton.tonal(
                            onPressed: () => _startPractice(
                              ch.id,
                              questionTypeId:
                                  ch.questionTypeId ?? subj.questionTypeId,
                            ),
                            child: const Text('开始速记'),
                          ),
                        ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 10),
            ],
        ],
      ),
    );
  }
}

class _MetricBox extends StatelessWidget {
  const _MetricBox({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Column(
        children: [
          Text(
            value,
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w800,
              color: Theme.of(context).colorScheme.primary,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _SujiNoteModalBody extends StatefulWidget {
  const _SujiNoteModalBody({required this.initialText});

  final String initialText;

  @override
  State<_SujiNoteModalBody> createState() => _SujiNoteModalBodyState();
}

class _SujiNoteModalBodyState extends State<_SujiNoteModalBody> {
  late final TextEditingController _ctrl;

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

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        TextField(
          controller: _ctrl,
          minLines: 3,
          maxLines: 6,
          decoration: const InputDecoration(
            labelText: '记忆要点 / 口诀',
            alignLabelWithHint: true,
          ),
        ),
        const SizedBox(height: 16),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('取消'),
            ),
            const SizedBox(width: 10),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(_ctrl.text.trim()),
              child: const Text('保存'),
            ),
          ],
        ),
      ],
    );
  }
}
