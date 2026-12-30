import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/models/models.dart';
import '../../core/state/app_providers.dart';
import '../../core/theme/qingmei_theme.dart';
import '../../core/utils/formatters.dart';
import '../../widgets/state_views.dart';

/// 学习效果测试页：
/// - 分段切换（随堂测试 / 分科测试 / 模考大赛 / 每日打卡）
/// - 可选班次/商品 SKU 筛选（`quizSkuList`）
/// - 分页测试卡片展示题量、已完成进度、得分徽章、开放时间窗口，并跳转 `/exercise/:paperId`
class QuizzesPage extends ConsumerStatefulWidget {
  const QuizzesPage({super.key});

  @override
  ConsumerState<QuizzesPage> createState() => _QuizzesPageState();
}

class _QuizzesPageState extends ConsumerState<QuizzesPage> {
  static const int _pageSize = 20;

  QuizCategory _category = QuizCategory.classroom;
  String? _selectedSkuId;
  List<QuizSkuOption> _skus = const [];

  final List<QuizItem> _items = [];
  bool _loading = true;
  bool _loadingMore = false;
  Object? _error;
  int _pageNum = 1;
  bool _hasMore = false;
  int _total = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final biz = ref.read(activeBusinessTypeProvider);
      _loadSkus(biz);
      _loadQuizzes(biz, reset: true);
    });
  }

  Future<void> _loadSkus(BusinessType biz) async {
    try {
      final list = await ref.read(qingMeiApiProvider).quizSkuList(biz);
      if (!mounted) return;
      setState(() {
        _skus = list;
        if (_selectedSkuId != null &&
            !list.any((e) => e.skuId == _selectedSkuId)) {
          _selectedSkuId = null;
        }
      });
    } catch (_) {
      // SKU filter is optional.
    }
  }

  Future<void> _loadQuizzes(BusinessType biz, {required bool reset}) async {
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
      final res = await ref.read(qingMeiApiProvider).quizList(
            QuizFilterParams(
              businessType: biz,
              category: _category,
              skuId: _selectedSkuId,
              pageNum: targetPage,
              pageSize: _pageSize,
            ),
          );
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
        _total = res.total;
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
        showQingMeiSnackBar(context, '加载更多测试失败：$e', isError: true);
      }
    }
  }

  void _openQuizPaper(QuizItem item) {
    final targetId =
        (item.paperId != null && item.paperId!.trim().isNotEmpty)
            ? item.paperId!
            : item.id;
    final route =
        '/exercise/${Uri.encodeComponent(targetId)}?title=${Uri.encodeComponent(item.title)}';
    context.go(route);
  }

  @override
  Widget build(BuildContext context) {
    final biz = ref.watch(activeBusinessTypeProvider);
    ref.listen<BusinessType>(activeBusinessTypeProvider, (prev, next) {
      if (prev != next) {
        setState(() => _selectedSkuId = null);
        _loadSkus(next);
        _loadQuizzes(next, reset: true);
      }
    });

    final width = MediaQuery.sizeOf(context).width;
    final isPhone = QingMeiBreakpoints.isPhone(width);
    final hPad = isPhone ? 14.0 : 24.0;

    return RefreshIndicator(
      onRefresh: () async {
        await Future.wait([
          _loadSkus(biz),
          _loadQuizzes(biz, reset: true),
        ]);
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
                    title: '学习效果测试',
                    subtitle: _total > 0
                        ? '${biz.displayName}阶段测验与模考检验，共 $_total 场测试'
                        : '${biz.displayName}随堂测试、分科测试、模考大赛与每日打卡',
                    icon: Icons.fact_check_rounded,
                    actions: [
                      OutlinedButton.icon(
                        onPressed: _loading
                            ? null
                            : () => _loadQuizzes(biz, reset: true),
                        icon: const Icon(Icons.refresh_rounded, size: 18),
                        label: const Text('刷新'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: SegmentedButton<QuizCategory>(
                      showSelectedIcon: false,
                      selected: {_category},
                      onSelectionChanged: (selection) {
                        final next = selection.first;
                        if (next != _category) {
                          setState(() => _category = next);
                          _loadQuizzes(biz, reset: true);
                        }
                      },
                      segments: [
                        for (final cat in QuizCategory.values)
                          ButtonSegment<QuizCategory>(
                            value: cat,
                            label: Text(cat.label),
                          ),
                      ],
                    ),
                  ),
                  if (_skus.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          ChoiceChip(
                            label: const Text('全部班次'),
                            selected: _selectedSkuId == null,
                            onSelected: (_) {
                              if (_selectedSkuId != null) {
                                setState(() => _selectedSkuId = null);
                                _loadQuizzes(biz, reset: true);
                              }
                            },
                          ),
                          const SizedBox(width: 8),
                          for (final sku in _skus) ...[
                            ChoiceChip(
                              label: Text(sku.name),
                              selected: _selectedSkuId == sku.skuId,
                              onSelected: (selected) {
                                final nextId = selected ? sku.skuId : null;
                                if (nextId != _selectedSkuId) {
                                  setState(() => _selectedSkuId = nextId);
                                  _loadQuizzes(biz, reset: true);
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
              child: QingMeiLoadingView(message: '正在加载测试列表...'),
            )
          else if (_error != null)
            SliverFillRemaining(
              hasScrollBody: false,
              child: QingMeiErrorView(
                error: _error!,
                onRetry: () => _loadQuizzes(biz, reset: true),
              ),
            )
          else if (_items.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: QingMeiEmptyView(
                icon: Icons.fact_check_outlined,
                title: '暂无${_category.label}安排',
                subtitle: _selectedSkuId != null
                    ? '当前班次下暂无测试，可切换回“全部班次”或查看其他测试类型。'
                    : '该分类下暂时没有可参与的测验，切换其他标签试试看。',
                action: _selectedSkuId != null
                    ? OutlinedButton.icon(
                        onPressed: () {
                          setState(() => _selectedSkuId = null);
                          _loadQuizzes(biz, reset: true);
                        },
                        icon: const Icon(Icons.clear_all_rounded, size: 18),
                        label: const Text('查看全部班次'),
                      )
                    : null,
              ),
            )
          else
            SliverPadding(
              padding: EdgeInsets.fromLTRB(hPad, 4, hPad, 28),
              sliver: SliverList.separated(
                itemCount: _items.length + (_hasMore ? 1 : 0),
                separatorBuilder: (_, _) => const SizedBox(height: 12),
                itemBuilder: (context, index) {
                  if (index == _items.length) {
                    return Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Center(
                        child: OutlinedButton.icon(
                          onPressed: _loadingMore
                              ? null
                              : () => _loadQuizzes(biz, reset: false),
                          icon: _loadingMore
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                      strokeWidth: 2),
                                )
                              : const Icon(Icons.expand_more_rounded),
                          label: Text(_loadingMore ? '正在加载...' : '加载更多测试'),
                        ),
                      ),
                    );
                  }
                  final item = _items[index];
                  return _QuizItemCard(
                    item: item,
                    onStartOrReview: () => _openQuizPaper(item),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

class _QuizItemCard extends StatelessWidget {
  const _QuizItemCard({
    required this.item,
    required this.onStartOrReview,
  });

  final QuizItem item;
  final VoidCallback onStartOrReview;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ext = context.qmColors;

    final ratio = item.questionCount > 0
        ? (item.doneCount / item.questionCount).clamp(0.0, 1.0)
        : 0.0;
    final isCompleted =
        item.questionCount > 0 && item.doneCount >= item.questionCount;
    final hasStarted = item.doneCount > 0 || item.score != null;

    final startStr = formatTimestamp(item.startTime);
    final endStr = formatTimestamp(item.endTime);
    final timeWindow = [
      if (startStr.isNotEmpty) startStr,
      if (endStr.isNotEmpty) endStr,
    ].join(' ~ ');

    final scoreText = item.score != null
        ? (item.maxScore != null && item.maxScore! > 0
            ? '${_fmtScore(item.score!)} / ${_fmtScore(item.maxScore!)} 分'
            : '${_fmtScore(item.score!)} 分')
        : null;

    return QingMeiSectionCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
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
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Text(
                  item.category.label,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: cs.onPrimaryContainer,
                  ),
                ),
              ),
              if (item.subjectName != null &&
                  item.subjectName!.trim().isNotEmpty)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                  decoration: BoxDecoration(
                    color: ext.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Text(
                    item.subjectName!,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ),
              if (item.skuName != null && item.skuName!.trim().isNotEmpty)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                  decoration: BoxDecoration(
                    color: cs.tertiaryContainer,
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Text(
                    item.skuName!,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: cs.onTertiaryContainer,
                    ),
                  ),
                ),
              if (item.status.trim().isNotEmpty)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                  decoration: BoxDecoration(
                    color: isCompleted
                        ? ext.successContainer
                        : ext.warningContainer,
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Text(
                    item.status,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: isCompleted ? ext.success : ext.warning,
                    ),
                  ),
                ),
              if (scoreText != null)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                  decoration: BoxDecoration(
                    color: ext.successContainer,
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.workspace_premium_rounded,
                          size: 14, color: ext.success),
                      const SizedBox(width: 4),
                      Text(
                        scoreText,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: ext.success,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            item.title,
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
          ),
          if (timeWindow.isNotEmpty) ...[
            const SizedBox(height: 6),
            Row(
              children: [
                Icon(Icons.schedule_rounded,
                    size: 14, color: cs.onSurfaceVariant),
                const SizedBox(width: 5),
                Expanded(
                  child: Text(
                    '测试时间：$timeWindow',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 12),
          Row(
            children: [
              Icon(Icons.assignment_turned_in_outlined,
                  size: 15, color: cs.onSurfaceVariant),
              const SizedBox(width: 5),
              Text(
                item.questionCount > 0
                    ? '已完成 ${item.doneCount} / ${item.questionCount} 题'
                    : '题量：${item.questionCount} 题',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: cs.onSurfaceVariant,
                ),
              ),
              const Spacer(),
              if (item.questionCount > 0)
                Text(
                  '${(ratio * 100).toStringAsFixed(0)}%',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: cs.primary,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(99),
            child: LinearProgressIndicator(
              value: ratio,
              minHeight: 6,
              backgroundColor: ext.surfaceContainerHigh,
              valueColor: AlwaysStoppedAnimation<Color>(
                isCompleted ? ext.success : cs.primary,
              ),
            ),
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            alignment: WrapAlignment.end,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (item.canExportCheckin)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                  decoration: BoxDecoration(
                    color: ext.surfaceContainer,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.verified_outlined,
                          size: 15, color: cs.primary),
                      const SizedBox(width: 4),
                      Text(
                        '支持打卡记录',
                        style: TextStyle(
                          fontSize: 12,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              FilledButton.icon(
                onPressed: onStartOrReview,
                icon: Icon(
                  hasStarted
                      ? Icons.description_outlined
                      : Icons.play_arrow_rounded,
                  size: 18,
                ),
                label: Text(isCompleted || item.score != null ? '查看试卷' : '开始测试'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  String _fmtScore(double v) {
    return v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(1);
  }
}
